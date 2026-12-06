---
title: "No alpine-init image until something needs it"
status: accepted
date: 2026-12-06
tickets: [MMZ-140]
---

# No alpine-init image until something needs it

## Context and problem statement

`alpine-base` and `alpine-minimal` moved here from `deamen/cifs` (MMZ-140, [#38](https://github.com/deamen/image_builder/pull/38)). The Fedora side has `fedora-init`, a base image that runs systemd as PID 1, so the obvious next step is an `alpine-init` to match. Should we add one?

## Decision drivers

- Every image listed in `.github/container-images.yml` is built, tested and rebuilt weekly in CI on two architectures, which costs runner time and upkeep.
- This repo only builds images that are in use (`docs 0006`).
- An init image is only worth having as the base of other images, or as a target for tests that manage services.

## Considered options

- Don't add `alpine-init` until something needs it
- Add `alpine-init` now, to mirror `fedora-init`

## Decision outcome

Chosen option: "Don't add `alpine-init` until something needs it", because nothing would build on it or run it today.

`fedora-init` exists because three images build on it and each needs systemd as PID 1: `fedora-codespace`, `fedora-molecule` and `fedora-dst`. Nothing on the Alpine side has that need:

- `alpine-base` and `alpine-minimal` are tool and dev containers. Scripts run them for one job and remove them, or someone works in their shell. Neither starts services.
- Every molecule scenario in `deamen/ansible_collections` targets `fedora-molecule`, and no role there manages services on Alpine.

**Add it when the first consumer appears.** That is an Alpine image that runs more than one service, or molecule coverage for Alpine hosts (an `alpine-molecule` built on it). Add it in the same PR as that consumer:

- `container/alpine/buildah_alpine-init.sh`, built on the local `alpine-base`.
- An entry in `.github/container-images.yml`, with the consumer listed after it the way `fedora-codespace` follows `fedora-init`.
- Tests in `container/alpine/tests`: structure tests, and an end-to-end test that a service comes up, like `container/fedora/tests/test_fedora-init.py`.

It is a new design, not a port of `buildah_fedora-init.sh`. Alpine's init is OpenRC on busybox `init`, not systemd, so the entrypoint, the stop signal and the masked units there don't carry over. Work out what OpenRC needs to run cleanly in a container when the image is written.

### Consequences

- Good, because CI builds no image that nothing uses.
- Good, because the image gets designed against a real consumer, which shows what it has to support.
- Bad, because the Alpine and Fedora directories are not symmetric, which can look like an omission. This record explains it.
- Bad, because the first Alpine image that needs an init system has to design and test `alpine-init` first.

### Confirmation

`ls container/alpine/buildah_alpine-init.sh` fails, unless the same PR that added it also added an image built on it or a molecule scenario that runs it.

## Pros and cons of the options

### Don't add `alpine-init` until something needs it

- Good, because there is nothing to build, test or maintain for an unused image.
- Bad, because adding it later takes design work, not a copy of the Fedora script.

### Add `alpine-init` now, to mirror `fedora-init`

- Good, because an Alpine image that needs an init system could start from it straight away.
- Bad, because it would be built and tested weekly with no consumer.
- Bad, because without a consumer there is no way to tell which services and OpenRC features it must support, so it would likely need rework when one arrives.

## More information

- MMZ-140: move the cifs alpine images to image_builder.
- [#38](https://github.com/deamen/image_builder/pull/38) and [#39](https://github.com/deamen/image_builder/pull/39): the `alpine-base` and `alpine-minimal` images.
- `docs 0006` (central decision log): drops the unused cifs alpine images, on the same reasoning.
- `deamen/cifs` had an `alpine/Dockerfile.alpine-init` from 2022: `alpine-base` plus the `openrc` package, with no entrypoint. It did not move here. It shows the starting point, not a finished init image.
