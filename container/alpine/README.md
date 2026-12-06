# alpine

Alpine Linux container images, built with buildah and published by
`.github/workflows/container-ci.yml` as multi-arch (amd64 and arm64) images on quay.io.

| Image | What it is |
|---|---|
| `quay.io/deamen/alpine-base` | Built from scratch out of Alpine's "mini root filesystem" tarball, after checking its sha256 and its GPG signature against Natanael Copa's pinned key. Packages upgraded. |
| `quay.io/deamen/alpine-minimal` | `alpine-base` plus the user `deamen`, who can run commands as root with `doas`. The default user. A tool and dev container, not a base for service images: it starts a shell (`/bin/sh`, busybox `ash`). |

## Alpine version

`alpine-base` follows the newest release of `ALPINE_BRANCH` in `alpine_vars.sh` (`v3.25`), so
the weekly CI run picks up point releases. Moving to a new branch is a change to that line, and
every image built from `alpine-base` moves with it. To build a given release:

```sh
ALPINE_VERSION=3.25.0 ./buildah_alpine-base.sh
```

## Building locally

```sh
make container.alpine-base                    # quay.io/deamen/alpine-base-amd64:latest
make container.alpine-minimal                 # builds alpine-base first
ARCH=arm64 make container.alpine-minimal      # on an arm64 host
```

`alpine-minimal` is built on the local `alpine-base-${ARCH}` image, not the published one.
`alpine-base` needs `curl`, `gpg` and `sha256sum` on the host.

These images moved here from `deamen/cifs`. They keep their names, so images and scripts that use
them need no change.
