#!/bin/bash
# Go to the next input source: turn the input method on or off where one is
# running and has something to switch to, else take the next keyboard layout.

set -uo pipefail

remote() {
  if command -v timeout >/dev/null 2>&1; then
    timeout 1 fcitx5-remote "$@" 2>/dev/null
  else
    fcitx5-remote "$@" 2>/dev/null
  fi
}

if command -v fcitx5-remote >/dev/null; then
  # 1 is off, 2 is on; anything else means that it is not running.
  before=$(remote)
  if [[ $before == [12] ]]; then
    remote -t
    [[ $(remote) == "$before" ]] || exit 0
  fi
fi
hyprctl switchxkblayout all next >/dev/null
