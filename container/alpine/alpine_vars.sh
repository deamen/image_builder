ARCH=${ARCH:-amd64}
# alpine-base follows the newest patch release of this branch, so the weekly rebuild picks up
# point releases. Moving to a new branch is a deliberate change here, since every image built
# FROM quay.io/deamen/alpine-base moves with it.
ALPINE_BRANCH=${ALPINE_BRANCH:-v3.22}
ALPINE_MIRROR=${ALPINE_MIRROR:-https://dl-cdn.alpinelinux.org/alpine}
# Natanael Copa signs the Alpine release tarballs: https://alpinelinux.org/downloads/
ALPINE_GPG_KEY_URI="https://alpinelinux.org/keys/ncopa.asc"
ALPINE_GPG_FINGERPRINT="0482D84022F52DF1C4E7CD43293ACD0907D9495A"
AUTHORS="deamen"
REGISTRY_URL="quay.io/deamen"
# Must match the IMAGE_NAME produced by buildah_alpine-base.sh, so images built on top of it use
# the locally built alpine-base rather than the published multi-arch
# quay.io/deamen/alpine-base:latest, which may be older. The per-arch alpine-base-${ARCH} is not
# published, so build it first (`make container.alpine-minimal` does this).
BASE_IMAGE="${REGISTRY_URL}/alpine-base-${ARCH}:latest"
BASE_CONTAINER="buildah from --arch $ARCH $BASE_IMAGE"
IMAGE_SOURCE="${IMAGE_SOURCE:-https://github.com/deamen/image_builder}"

set_container_annotations() {
    local ctr="$1"
    buildah config --label org.opencontainers.image.authors=${AUTHORS} "$ctr"
    buildah config --label org.opencontainers.image.title=${IMAGE_TITLE} "$ctr"
    buildah config --label org.opencontainers.image.source=${IMAGE_SOURCE} "$ctr"
}

update_and_upgrade_packages() {
    echo "Updating and upgrading packages in container $1..."
    local ctr="$1"
    # Keep the index in /var/cache/apk, as the cifs images did: images and scripts built on these
    # run a bare `apk add`, which needs it (deamen/dtb-builder does)
    buildah run "$ctr" apk update
    buildah run "$ctr" apk upgrade --no-cache
}

add_packages() {
    echo "Adding packages: $2 to container $1 ..."
    local ctr="$1"
    shift
    local packages=("$@")
    buildah run "$ctr" apk add --no-cache "${packages[@]}"
}

commit_and_squash() {
    echo "Committing and squashing container $1 into image $2 ..."
    local ctr="$1"
    local image_name="$2"
    buildah commit --squash "$ctr" "${image_name}"
}

set_default_cmd() {
    echo "Setting default command for container $1 to $2 ..."
    local ctr="$1"
    local cmd="$2"
    buildah config --cmd "$cmd" "$ctr"
}
