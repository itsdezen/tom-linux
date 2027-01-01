#!/bin/bash
# Go to the next input source: turn the input method on or off where one is
# running and has something to switch to, else take the next keyboard layout.

set -uo pipefail

if command -v fcitx5-remote >/dev/null; then
  # 1 is off, 2 is on; anything else means that it is not running.
  before=$(fcitx5-remote 2>/dev/null)
  if [[ $before == [12] ]]; then
    fcitx5-remote -t
    [[ $(fcitx5-remote 2>/dev/null) == "$before" ]] || exit 0
  fi
fi
hyprctl switchxkblayout all next >/dev/null
