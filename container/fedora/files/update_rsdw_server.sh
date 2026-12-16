#!/bin/bash
set -e

# Runs as an optional ("-") ExecStartPre, so a failed update (e.g. no network)
# still starts the server on the installed version. Clients must run the same
# version as the server, so updating on every start keeps the two in step.

echo "Updating the RuneScape: Dragonwilds server using SteamCMD..."
"$STEAMCMD_PATH" +runscript /opt/jagex/update_rsdw.steamcmd
