#!/bin/bash
set -e

# alpine-base plus an unprivileged user that can run commands as root with doas. A tool and dev
# container, not a base for service images: it starts a shell (/bin/sh, busybox ash).
CONTAINER_USER=${CONTAINER_USER:-deamen}

source "$(dirname "$0")/alpine_vars.sh"
IMAGE_TITLE=${IMAGE_TITLE:-alpine-minimal}
IMAGE_NAME=${IMAGE_NAME:-${REGISTRY_URL}/${IMAGE_TITLE}-${ARCH}}

# Build on the locally built alpine-base image. It is not published per arch, so
# `make container.alpine-base` must run first.
ctr=$(eval "$BASE_CONTAINER")

set_container_annotations "$ctr"

update_and_upgrade_packages "$ctr"

add_packages "$ctr" doas

buildah run "$ctr" adduser -D "${CONTAINER_USER}"

# Allow the default user to run commands as root with doas, without a password
buildah run "$ctr" sh -c "echo 'permit nopass ${CONTAINER_USER} as root' > /etc/doas.d/${CONTAINER_USER}.conf"

# Set the default user and working directory for the container
buildah config --user "${CONTAINER_USER}" "$ctr"
buildah config --workingdir "/home/${CONTAINER_USER}" "$ctr"

set_default_cmd "$ctr" "/bin/sh"

commit_and_squash "$ctr" "${IMAGE_NAME}"

# Remove the container after committing the image
buildah rm "$ctr"
