#!/bin/bash
# Copies an entry of the clipboard history again and pastes it into the window
# that has the keyboard: paste-copied.sh <store> <id>. Used by Clipboard.qml.

set -euo pipefail

cliphist -db-path "$1" decode "$2" | wl-copy
sleep 0.15
hyprctl dispatch 'tom.actions["app.paste"]' >/dev/null
