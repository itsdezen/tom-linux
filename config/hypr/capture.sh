#!/bin/bash
# What the screenshot options (Super+Shift+5) do besides plain screenshots:
#   capture.sh screen|region|copy-region   a screenshot, see screenshot.sh
#   capture.sh color                       copy the color of a pixel
#   capture.sh text                        copy the text in a part of the screen
#   capture.sh record screen|region        record until this gets SIGTERM
# `record` prints "recording <file>" once it starts, and ends with 3 if no part
# was chosen; the shell reports the rest. Used by shell/services/Capture.qml.

set -uo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

say() { notify-send -a Tom "$1" "${2:-}" 2>/dev/null || hyprctl notify 1 5000 0 "$1 ${2:-}" >/dev/null; }
monitor() { hyprctl monitors -j | jq -r 'first(.[] | select(.focused) | .name) // empty'; }

# The menu that this was chosen from has to be off the screen first.
sleep 0.2

case ${1:-} in
  screen) exec bash "$here/screenshot.sh" screen "$(monitor)" ;;
  region) exec bash "$here/screenshot.sh" region ;;
  copy-region) exec bash "$here/screenshot.sh" region "" copy ;;
  color)
    # Escape cancels.
    color=$(hyprpicker --no-fancy) && [[ $color == '#'* ]] || exit 0
    printf '%s' "$color" | wl-copy
    say "Color copied" "$color"
    ;;
  text)
    area=$(slurp) || exit 0
    # Languages come as packages, tesseract-data-*; osd is not a language.
    languages=$(tesseract --list-langs 2>/dev/null | tail -n +2 | grep -vx osd | paste -sd + -)
    text=$(grim -g "$area" - | tesseract stdin stdout -l "${languages:-eng}" --psm 6 --dpi 300 2>/dev/null)
    if [[ -z ${text//[[:space:]]/} ]]; then
      say "No text found"
      exit 0
    fi
    printf '%s' "$text" | wl-copy --type text/plain
    say "Text copied" "${text:0:200}"
    ;;
  record)
    if [[ ${2:-} == region ]]; then
      area=$(slurp) || exit 3
      target=(-g "$area")
    else
      target=(-o "$(monitor)")
    fi
    videos=$(xdg-user-dir VIDEOS 2>/dev/null) || videos=""
    [[ -n $videos && $videos != "$HOME" ]] || videos=$HOME/Videos
    file=$videos/Recordings/$(date +%Y-%m-%d_%H-%M-%S).mp4
    mkdir -p "${file%/*}" || exit 1
    echo "recording $file"
    # On the CPU, which works with every graphics driver. Without sound.
    exec wf-recorder "${target[@]}" -c libx264 -f "$file" >/dev/null
    ;;
  *)
    echo "usage: capture.sh screen|region|copy-region|color|text|record [screen|region]" >&2
    exit 2
    ;;
esac
