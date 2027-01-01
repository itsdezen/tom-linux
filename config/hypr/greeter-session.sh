#!/bin/bash
# The Tom desktop session as the login screen, autologin and the text fallback
# start it: Hyprland under uwsm. default/wayland-sessions/tom.desktop runs the
# same command from a display manager.
#

set -euo pipefail

# greetd clears the session class after PAM, so restore it for the session
# start to export.
export XDG_SESSION_CLASS=user

# Keep an older or partial root usable before the uwsm package reaches it.
if ! command -v uwsm >/dev/null 2>&1; then
  exec "${TOM_START_HYPRLAND:-/usr/bin/start-hyprland}"
fi

# Keep the login console clean while Hyprland starts, as greetd's journal does.
if command -v systemd-cat >/dev/null 2>&1; then
  exec systemd-cat --identifier=tom-session uwsm start -g -1 -e -D Hyprland hyprland.desktop
fi
exec uwsm start -g -1 -e -D Hyprland hyprland.desktop
