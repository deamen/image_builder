#!/bin/bash
set -e

# Runs as root ("+" in rsdw.service) and as a mandatory ExecStartPre, so a
# missing owner ID stops the unit instead of letting the server crash-loop.

CONFIG_DIR="${RSDW_DATA_DIR}/Config/LinuxServer"
CONFIG_FILE="${CONFIG_DIR}/DedicatedServer.ini"

# A bind-mounted host directory keeps its host ownership, the server needs to
# write config, saves and logs into it
mkdir -p "${CONFIG_DIR}" "${RSDW_DATA_DIR}/SaveGames"
chown -R rsdw:rsdw "${RSDW_DATA_DIR}"

# Seed the config only if there is none: the server rewrites this file (it adds
# ServerGuid and the admin list), so an existing one is never replaced
if [ ! -e "${CONFIG_FILE}" ]; then
    install -o rsdw -g rsdw -m 0640 /opt/jagex/DedicatedServer.ini.template "${CONFIG_FILE}"
    echo "Created ${CONFIG_FILE} from the template."
fi

if ! grep -qE '^OwnerId=[^[:space:]]+' "${CONFIG_FILE}"; then
    echo "Error: OwnerId is not set in ${CONFIG_FILE}. Set it to your Player ID (bottom of the in-game Settings menu) and start rsdw.service again." >&2
    exit 1
fi
