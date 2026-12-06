# Alpine container tests

Checks for the Alpine images in `container/alpine`. The Makefile is the same as the one in
`container/fedora/tests`, see its README for how it discovers and runs tests.

```sh
make container-structure-test-alpine-base IMAGE=quay.io/deamen/alpine-base-amd64:latest
make container-structure-test-alpine-minimal IMAGE=quay.io/deamen/alpine-minimal-amd64:latest
```

`container-structure-test` runs images through the Docker daemon, so copy a buildah image there
first: `buildah push "$IMAGE" "docker-daemon:$IMAGE"`.

`.github/workflows/container-ci.yml` runs every target here that ends in `-<image>` against
`quay.io/deamen/<image>-<arch>:latest`, building `alpine-base` first.
