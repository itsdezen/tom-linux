#!/bin/bash
# Turns the touchpad on or off: touchpad.sh toggle|on|off. The name of one that
# is off waits in the runtime folder, for actions.lua to read after a reload; it
# is gone after logging out.

set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
off=${XDG_RUNTIME_DIR:?}/tom-touchpad-off

# The shell shows it; without the shell it is a notification.
show() {
  [[ $(quickshell ipc -p "$root/shell" call shell osd "touchpad-$1" 2>/dev/null) == true ]] || say "Touchpad $1"
}
say() { notify-send -a Tom "$1" 2>/dev/null || hyprctl notify 1 3000 0 "$1" >/dev/null; }

# The name goes into Lua code, so nothing that could end a string there.
name=$("$root/bin/tom-hw-touchpad") && [[ $name != *[\"\\[:cntrl:]]* ]] || {
  say "No touchpad found"
  exit 0
}
want=${1:-toggle}
if [[ $want == toggle ]]; then
  [[ -e $off ]] && want=on || want=off
fi
if [[ $want == on ]]; then
  rm -f "$off"
  hyprctl eval "hl.device({ name = \"$name\", enabled = true })" >/dev/null
  show on
else
  printf '%s\n' "$name" >"$off"
  hyprctl eval "hl.device({ name = \"$name\", enabled = false })" >/dev/null
  show off
fi
