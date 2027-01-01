#!/bin/bash
# Run the desktop shell for the length of the session, and start it again if it
# stops. That matters most while the screen is locked: only a running shell can
# show the password field. After five quick stops in a row it gives up.

set -uo pipefail

shell=${TOM_PATH:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)}/shell
# Quickshell follows only the folders of apps that are there when it starts.
mkdir -p "${XDG_DATA_HOME:-$HOME/.local/share}/applications" || :
quick=0
while ((quick < 5)); do
  started=$SECONDS
  # 0 is a normal end, such as `quickshell kill`.
  quickshell -p "$shell" && exit 0
  if ((SECONDS - started < 10)); then quick=$((quick + 1)); else quick=0; fi
  sleep 1
done
hyprctl notify 3 30000 0 "The desktop shell keeps stopping. Open a terminal with Super+Return and run: quickshell -p $shell"
exit 1
