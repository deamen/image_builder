#!/bin/bash
set -euo pipefail

# Builds alpine-base from scratch, out of Alpine's "mini root filesystem" tarball
# (https://alpinelinux.org/downloads/). The tarball is checked against its sha256 and its GPG
# signature, which must come from the pinned ALPINE_GPG_FINGERPRINT, before it is used.
#
# ALPINE_VERSION picks a release, e.g. 3.25.0. Unset, it is the newest release of ALPINE_BRANCH.
# Needs curl, gpg and sha256sum on the host.

source "$(dirname "$0")/alpine_vars.sh"
IMAGE_TITLE=${IMAGE_TITLE:-alpine-base}
IMAGE_NAME=${IMAGE_NAME:-${REGISTRY_URL}/${IMAGE_TITLE}-${ARCH}}

# Alpine names the architectures differently from buildah, which keeps using ARCH
case "$ARCH" in
    amd64) ALPINE_ARCH=x86_64 ;;
    arm64) ALPINE_ARCH=aarch64 ;;
    *) echo "Unsupported ARCH: ${ARCH}" >&2; exit 1 ;;
esac

if [ -n "${ALPINE_VERSION:-}" ]; then
    ALPINE_BRANCH="v$(echo "${ALPINE_VERSION}" | cut -d. -f1,2)"
fi
RELEASE_URI="${ALPINE_MIRROR}/${ALPINE_BRANCH}/releases/${ALPINE_ARCH}"

fetch() {
    curl -fsSL --retry 5 --retry-all-errors "$@"
}

if [ -z "${ALPINE_VERSION:-}" ]; then
    # Each entry lists its version before its flavor
    ALPINE_VERSION=$(fetch "${RELEASE_URI}/latest-releases.yaml" |
        awk '$1 == "version:" { v = $2 } $1 == "flavor:" && $2 == "alpine-minirootfs" { print v; exit }')
    if [ -z "${ALPINE_VERSION}" ]; then
        echo "No alpine-minirootfs release found in ${RELEASE_URI}/latest-releases.yaml" >&2
        exit 1
    fi
fi

TARBALL="alpine-minirootfs-${ALPINE_VERSION}-${ALPINE_ARCH}.tar.gz"
echo "Building ${IMAGE_NAME} from ${RELEASE_URI}/${TARBALL}"

TMP_DIR=$(mktemp -d)
ctr=""
cleanup() {
    GNUPGHOME="${TMP_DIR}/gnupg" gpgconf --kill gpg-agent 2>/dev/null || true
    rm -rf "${TMP_DIR}"
    if [ -n "$ctr" ]; then
        buildah rm "$ctr" >/dev/null || true
    fi
}
trap cleanup EXIT

fetch -o "${TMP_DIR}/${TARBALL}" "${RELEASE_URI}/${TARBALL}"
fetch -o "${TMP_DIR}/${TARBALL}.sha256" "${RELEASE_URI}/${TARBALL}.sha256"
fetch -o "${TMP_DIR}/${TARBALL}.asc" "${RELEASE_URI}/${TARBALL}.asc"
fetch -o "${TMP_DIR}/signing-key.asc" "${ALPINE_GPG_KEY_URI}"

echo "Verifying the tarball checksum..."
(cd "${TMP_DIR}" && sha256sum -c "${TARBALL}.sha256")

echo "Verifying the tarball signature..."
export GNUPGHOME="${TMP_DIR}/gnupg"
mkdir -m 0700 "${GNUPGHOME}"
gpg --batch --quiet --import "${TMP_DIR}/signing-key.asc"
# The last field of VALIDSIG is the fingerprint of the signer's primary key. Check it, not only
# gpg's exit code, so a key swapped on the download site is refused.
signer=$(gpg --batch --status-fd 1 --verify "${TMP_DIR}/${TARBALL}.asc" "${TMP_DIR}/${TARBALL}" 2>/dev/null |
    awk '$2 == "VALIDSIG" { print $NF }')
if [ "${signer}" != "${ALPINE_GPG_FINGERPRINT}" ]; then
    echo "Bad signature on ${TARBALL}: signed by '${signer}', expected ${ALPINE_GPG_FINGERPRINT}" >&2
    exit 1
fi
unset GNUPGHOME

ctr=$(buildah from --arch "${ARCH}" scratch)

# buildah add unpacks a local tarball
buildah add "$ctr" "${TMP_DIR}/${TARBALL}" /

set_container_annotations "$ctr"
buildah config --label org.opencontainers.image.version="${ALPINE_VERSION}" "$ctr"

update_and_upgrade_packages "$ctr"

set_default_cmd "$ctr" "/bin/sh"

commit_and_squash "$ctr" "${IMAGE_NAME}"

echo "Built ${IMAGE_NAME} from Alpine ${ALPINE_VERSION}"
