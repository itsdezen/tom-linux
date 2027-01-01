#!/bin/bash
# Lighter effects for a session that Hyprland draws on the CPU, as in most
# virtual machines. The renderer is only known once Hyprland runs, after it read
# its configuration, so this leaves a mark for the session and reloads;
# rendering.lua and the shell read the mark.

set -uo pipefail

[[ -n ${XDG_RUNTIME_DIR:-} && -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] || exit 0
mark=$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/tom-software-rendering
[[ ! -e $mark ]] || exit 0

tom=${TOM_PATH:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)}
# At first Hyprland has not opened its graphics device yet, which gives 2.
for ((try = 0; try < 20; try++)); do
  "$tom/bin/tom-hw-software-rendering" >/dev/null 2>&1
  answer=$?
  ((answer == 2)) || break
  sleep 0.5
done
((answer == 0)) || exit 0
echo yes >"$mark"
hyprctl reload >/dev/null
