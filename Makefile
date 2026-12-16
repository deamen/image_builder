.ONESHELL:   # Enable single-shell mode for all recipes in this Makefile
# Makefile for image_builder

# Detect WSL and set PACKER accordingly
ifeq ($(shell grep -i microsoft /proc/version 2>/dev/null),)
PACKER=/usr/bin/packer
else
PACKER=packer.exe
endif

.PHONY: container qemu qemu.alpine container.fedora-init container.fedora-codespace container.fedora-molecule container.fedora-dst container.fedora-rsdw container.alpine-base container.alpine-minimal

CONTAINER_TARGETS := container.fedora-init container.fedora-codespace container.fedora-molecule container.alpine-base container.alpine-minimal
QEMU_TARGETS := qemu.alpine

container:
	@for target in $(CONTAINER_TARGETS); do \
		$(MAKE) $$target; \
	done

qemu:
	@for target in $(QEMU_TARGETS); do \
		$(MAKE) $$target; \
	done

qemu.alpine:
	cd qemu/alpine
	$(PACKER) build  -var build_password='$(shell pwgen --capitalize --numerals --symbols 20 1)' -on-error=ask -force -only qemu.alpine .

container.fedora-init:
	cd container/fedora && ./buildah_fedora-init.sh

container.fedora-codespace:
	cd container/fedora && ./buildah_fedora-codespace.sh

container.fedora-molecule:
	cd container/fedora && ./buildah_fedora-molecule.sh

# fedora-dst is built on the local fedora-init-$(ARCH) image (see INIT_IMAGE in
# fedora_vars.sh), so build that first. Not in CONTAINER_TARGETS since it pulls
# several GB of game files.
container.fedora-dst: container.fedora-init
	cd container/fedora && ./buildah_fedora-dst.sh

# fedora-rsdw (RuneScape: Dragonwilds dedicated server) is built on fedora-init
# like fedora-dst, and left out of CONTAINER_TARGETS for the same reason: it
# pulls several GB of game files.
container.fedora-rsdw: container.fedora-init
	cd container/fedora && ./buildah_fedora-rsdw.sh

container.alpine-base:
	cd container/alpine && ./buildah_alpine-base.sh

# alpine-minimal is built on the local alpine-base-$(ARCH) image (see BASE_IMAGE in
# alpine_vars.sh), so build that first.
container.alpine-minimal: container.alpine-base
	cd container/alpine && ./buildah_alpine-minimal.sh
