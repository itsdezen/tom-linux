#!/bin/bash
# Lock the screen when nobody can see it any more, and light it when somebody
# can: lid.sh closed|opened|display-removed.
# Used by lid.lua.

set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)

closed() { "$root/bin/tom-hw-laptop-closed"; }

if [[ ${1:-} == opened ]]; then
  # logind may take a moment to notice, and Hyprland can repeat an old event.
  closed && sleep 0.2 && closed && exit 0
  hyprctl dispatch 'hl.dsp.dpms({ action = "enable" })' >/dev/null
  exit 0
fi
if [[ ${1:-} == display-removed ]]; then
  # Many displays come back by themselves after a moment.
  sleep 3
  closed || exit 0
fi
"$root/bin/tom-hw-external-monitors" && exit 0
"$root/bin/tom" lock ||
  hyprctl notify 3 10000 0 "The screen is NOT locked. The desktop shell did not answer."
