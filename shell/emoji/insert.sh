#!/bin/bash
# Puts text on the clipboard and pastes it into the window that has the keyboard
# once the picker is gone. It stays on the clipboard, for apps that take no
# paste. Used by EmojiPicker.qml.

set -euo pipefail

printf '%s' "$1" | wl-copy --type text/plain
sleep 0.15
hyprctl dispatch 'tom.actions["app.paste"]' >/dev/null
