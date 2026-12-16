#!/bin/bash
set -e

# RuneScape: Dragonwilds dedicated server (Steam app 4019830, anonymous login).
# The server is a native Linux Unreal Engine build that only needs glibc, the
# 32-bit glibc is for SteamCMD.
STEAMCMD_PACKAGES="glibc.i686 tar gzip"
STEAMCMD_URL="https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz"
RSDW_APP_ID=4019830
# The Unreal server refuses to start as root ("Refusing to run with the root
# privileges."), so the server and its updates run as this user. Fixed UID so
# a host directory can be chowned to it before it is bind-mounted.
RSDW_USER=rsdw
RSDW_UID=1000
RSDW_HOME="/home/${RSDW_USER}"
RSDW_BASE_DIR="/opt/jagex"
STEAMCMD_DIR="${RSDW_BASE_DIR}/steamcmd"
STEAMCMD_PATH="${STEAMCMD_DIR}/steamcmd.sh"
RSDW_INSTALL_DIR="${RSDW_BASE_DIR}/rsdw"
# The server keeps its config (Config/LinuxServer/DedicatedServer.ini), worlds
# (SaveGames) and logs (Logs) in RSDragonwilds/Saved, so that directory is a
# symlink into this volume and survives image rebuilds and game updates.
RSDW_DATA_DIR="${RSDW_BASE_DIR}/rsdw_data"

source "$(dirname "$0")/fedora_vars.sh"
IMAGE_TITLE=${IMAGE_TITLE:-fedora-rsdw}
IMAGE_NAME=${IMAGE_NAME:-${REGISTRY_URL}/${IMAGE_TITLE}-${ARCH}}

# The server and SteamCMD are x86 only, fail early rather than after pulling
# several GB of game files
if [ "$ARCH" != "amd64" ]; then
    echo "Error: ${IMAGE_TITLE} only supports ARCH=amd64 (got ${ARCH})" >&2
    exit 1
fi

# Built on fedora-init for systemd as PID 1, like fedora-dst: the server runs as
# a systemd unit that updates it on every start.
ctr=$(eval "$INIT_CONTAINER")

set_container_annotations "$ctr"

add_packages $ctr ${STEAMCMD_PACKAGES}

buildah run $ctr useradd --uid ${RSDW_UID} --user-group --create-home \
    --home-dir ${RSDW_HOME} ${RSDW_USER}
buildah run $ctr mkdir -p ${STEAMCMD_DIR} ${RSDW_INSTALL_DIR} ${RSDW_DATA_DIR}
# SteamCMD updates itself in place, so the user must own its directory as well
buildah run $ctr chown ${RSDW_USER}:${RSDW_USER} ${STEAMCMD_DIR} ${RSDW_INSTALL_DIR} ${RSDW_DATA_DIR}

run_as_rsdw() {
    buildah run --user ${RSDW_USER} --env HOME=${RSDW_HOME} $ctr "$@"
}

# Install SteamCMD
# Single quotes around the URL so it isn't terminating the outer double quotes
run_as_rsdw sh -c "curl -fsSL '$STEAMCMD_URL' | tar zxf - -C ${STEAMCMD_DIR}"
# SteamCMD's first run updates itself and commonly exits non-zero (e.g. 7)
# even though it succeeded. A really broken SteamCMD still fails the build at
# the install runscript below.
run_as_rsdw "$STEAMCMD_PATH" +quit || true

# SteamCMD scripts: install validates every file, update only fetches changes
buildah run $ctr sh -c "cat > ${RSDW_BASE_DIR}/install_rsdw.steamcmd << 'EOF'
@ShutdownOnFailedCommand 1
@NoPromptForPassword 1
force_install_dir ${RSDW_INSTALL_DIR}
login anonymous
app_update ${RSDW_APP_ID} validate
quit
EOF"
buildah run $ctr sh -c "cat > ${RSDW_BASE_DIR}/update_rsdw.steamcmd << 'EOF'
@ShutdownOnFailedCommand 1
@NoPromptForPassword 1
force_install_dir ${RSDW_INSTALL_DIR}
login anonymous
app_update ${RSDW_APP_ID}
quit
EOF"
# The first app_update after SteamCMD has updated itself fails with "Failed to
# install app '4019830' (Missing configuration)", a second attempt works
for attempt in 1 2 3; do
    if run_as_rsdw "$STEAMCMD_PATH" +runscript ${RSDW_BASE_DIR}/install_rsdw.steamcmd; then
        break
    fi
    if [ "$attempt" -eq 3 ]; then
        echo "Error: SteamCMD failed to install app ${RSDW_APP_ID} after ${attempt} attempts" >&2
        exit 1
    fi
    echo "SteamCMD install attempt ${attempt} failed, retrying..."
done

# The server creates Saved on first start, so it isn't in the depot and
# SteamCMD updates leave the symlink alone
run_as_rsdw ln -s ${RSDW_DATA_DIR} ${RSDW_INSTALL_DIR}/RSDragonwilds/Saved

# Label the image with the installed Steam build, update_fedora-rsdw.sh compares
# it with the public branch's build to decide whether to rebuild
RSDW_BUILD_ID=$(buildah run $ctr sed -n 's/^[[:space:]]*"buildid"[[:space:]]*"\([0-9]*\)".*/\1/p' \
    ${RSDW_INSTALL_DIR}/steamapps/appmanifest_${RSDW_APP_ID}.acf)
if [ -z "$RSDW_BUILD_ID" ]; then
    echo "Error: no buildid in appmanifest_${RSDW_APP_ID}.acf" >&2
    exit 1
fi
buildah config --label rsdw.steam.buildid=${RSDW_BUILD_ID} $ctr

# Keep SteamCMD's download cache out of the image
buildah run $ctr rm -rf ${RSDW_INSTALL_DIR}/steamapps/downloading ${RSDW_INSTALL_DIR}/steamapps/temp

buildah config --env STEAMCMD_PATH=${STEAMCMD_PATH} $ctr
buildah config --env RSDW_INSTALL_DIR=${RSDW_INSTALL_DIR} $ctr
buildah config --env RSDW_DATA_DIR=${RSDW_DATA_DIR} $ctr

buildah copy --chmod=0644 $ctr "$(dirname "$0")/files/rsdw_DedicatedServer.ini" ${RSDW_BASE_DIR}/DedicatedServer.ini.template
buildah copy --chmod=0755 $ctr "$(dirname "$0")/files/prepare_rsdw_server.sh" /usr/local/bin/prepare_rsdw_server.sh
buildah copy --chmod=0755 $ctr "$(dirname "$0")/files/update_rsdw_server.sh" /usr/local/bin/update_rsdw_server.sh
buildah copy $ctr "$(dirname "$0")/files/rsdw.service" /etc/systemd/system/rsdw.service
buildah run $ctr systemctl enable rsdw.service

# No CMD/ENTRYPOINT here: fedora-init already starts /sbin/init as PID 1

buildah config --volume ${RSDW_DATA_DIR} $ctr
# Game port and beacon port
buildah config --port "7777/udp" $ctr
buildah config --port "8888/udp" $ctr

commit_and_squash $ctr ${IMAGE_NAME}

# Remove the container after committing the image
buildah rm $ctr
