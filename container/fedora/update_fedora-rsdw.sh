#!/bin/bash
set -euo pipefail

# Rebuilds the local fedora-rsdw image when Steam has a newer server build than
# the one in the image, or when the image is older than RSDW_IMAGE_MAX_AGE_DAYS
# (so Fedora updates get in too), then runs `podman auto-update` so containers
# created with AutoUpdate=local restart on the new image.
#
# Meant to run from a systemd timer as the user that runs the server. The image
# is never pushed: it holds Jagex's server files, which may not be
# redistributed.
#
# Usage: update_fedora-rsdw.sh [--force]

cd "$(dirname "$0")"
source ./fedora_vars.sh

RSDW_APP_ID=4019830
IMAGE="${REGISTRY_URL}/fedora-rsdw-${ARCH}:latest"
MAX_AGE_DAYS=${RSDW_IMAGE_MAX_AGE_DAYS:-7}

# Prints the public branch's build ID, or nothing if Steam can't be reached.
# Runs SteamCMD from the current image, so the host needs no SteamCMD of its own.
latest_build_id() {
    local out build_id attempt
    for attempt in 1 2; do
        out=$(podman run --rm --pull=never --user rsdw --env HOME=/home/rsdw \
            --entrypoint /opt/jagex/steamcmd/steamcmd.sh "$IMAGE" \
            +login anonymous +app_info_update 1 +app_info_print ${RSDW_APP_ID} +quit 2>&1) || true
        build_id=$(awk '/"branches"/ {b=1} b && /"public"/ {p=1}
            p && /"buildid"/ {gsub(/"/, "", $2); print $2; exit}' <<<"$out")
        if [ -n "$build_id" ]; then
            echo "$build_id"
            return
        fi
    done
}

reason=""
if [ "${1:-}" = "--force" ]; then
    reason="--force"
elif ! podman image exists "$IMAGE"; then
    reason="there is no ${IMAGE}"
else
    current=$(podman image inspect --format '{{ index .Labels "rsdw.steam.buildid" }}' "$IMAGE")
    created=$(podman image inspect --format '{{ .Created.Unix }}' "$IMAGE")
    age_days=$(( ($(date +%s) - created) / 86400 ))
    latest=$(latest_build_id)
    if [ -z "$latest" ]; then
        echo "Warning: could not get the latest build ID of app ${RSDW_APP_ID} from Steam" >&2
    elif [ "$latest" != "$current" ]; then
        reason="Steam has build ${latest}, the image has ${current:-none}"
    fi
    if [ -z "$reason" ] && [ "$age_days" -ge "$MAX_AGE_DAYS" ]; then
        reason="the image is ${age_days} days old"
    fi
    if [ -z "$reason" ]; then
        echo "${IMAGE} is up to date (build ${current}, ${age_days} days old)"
        exit 0
    fi
fi

echo "Rebuilding ${IMAGE}: ${reason}"

# A failed build leaves its working container behind, with up to several GB of
# game files in it. Remove the ones this run created.
before=$(buildah containers --quiet --notruncate | sort)
cleanup_failed_build() {
    comm -13 <(echo "$before") <(buildah containers --quiet --notruncate | sort) |
        xargs --no-run-if-empty buildah rm
}
trap cleanup_failed_build ERR

./buildah_fedora-init.sh
./buildah_fedora-rsdw.sh
trap - ERR

# Restart containers on the new image. Their old image is still in use until
# then, so prune afterwards.
podman auto-update
podman image prune --force
