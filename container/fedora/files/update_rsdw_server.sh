#!/bin/bash
set -e

# Runs as an optional ("-") ExecStartPre, so a failed update (e.g. no network)
# still starts the server on the installed version. Clients must run the same
# version as the server, so updating on every start keeps the two in step.

echo "Updating the RuneScape: Dragonwilds server using SteamCMD..."
# The first app_update after SteamCMD has updated itself fails with "Missing
# configuration", a second attempt works
for attempt in 1 2 3; do
    if "$STEAMCMD_PATH" +runscript /opt/jagex/update_rsdw.steamcmd; then
        exit 0
    fi
    echo "SteamCMD update attempt ${attempt} failed."
done
exit 1
