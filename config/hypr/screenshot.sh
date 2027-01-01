#!/bin/bash
# Take a screenshot: screenshot.sh <screen|region> <monitor> [copy]
# Saves it to the Pictures folder and copies it, or with "copy" only copies it.

set -euo pipefail

say() {
  if command -v notify-send >/dev/null; then
    notify-send -a Tom "$1" "${2:-}" || true
  else
    hyprctl notify 1 5000 0 "$1 ${2:-}" >/dev/null || true
  fi
}

mode=${1:-screen}
monitor=${2:-}
copy=${3:-}
tools=(grim)
[[ -z $copy ]] || tools+=(wl-copy)
[[ $mode != region ]] || tools+=(slurp)
for tool in "${tools[@]}"; do
  command -v "$tool" >/dev/null || {
    say "No screenshot taken" "This needs $tool, which is not installed."
    exit 1
  }
done

arguments=()
if [[ $mode == region ]]; then
  # Escape cancels.
  area=$(slurp) || exit 0
  arguments=(-g "$area")
elif [[ -n $monitor ]]; then
  arguments=(-o "$monitor")
fi

if [[ -n $copy ]]; then
  picture=$(mktemp)
  trap 'rm -f "$picture"' EXIT
  if grim ${arguments[@]+"${arguments[@]}"} "$picture"; then
    wl-copy --type image/png <"$picture"
    say "Screenshot copied"
    exit 0
  fi
  say "No screenshot taken" "grim could not read the screen."
  exit 1
fi

pictures=$(xdg-user-dir PICTURES 2>/dev/null) || pictures=""
[[ -n $pictures && $pictures != "$HOME" ]] || pictures=$HOME/Pictures
file=$pictures/Screenshots/$(date +%Y-%m-%d_%H-%M-%S).png
mkdir -p "${file%/*}"
if ! grim ${arguments[@]+"${arguments[@]}"} "$file"; then
  say "No screenshot taken" "grim could not read the screen."
  exit 1
fi
if command -v wl-copy >/dev/null; then
  wl-copy --type image/png <"$file"
fi
say "Screenshot saved" "$file"
