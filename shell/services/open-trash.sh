#!/bin/bash
# Open the Trash in the file manager, never in a web browser.
# `xdg-open trash:///` has no default handler in a core Tom install and can
# fall back to the browser, so prefer the file manager directly, then GIO's
# trash scheme. With neither, say so instead of opening anything else.

set -u

trash_uri="trash:///"
trash_path=${1:-}
if [[ -z $trash_path ]]; then
  data_home=${XDG_DATA_HOME:-}
  [[ $data_home == /* ]] || data_home=${HOME:-}/.local/share
  trash_path=$data_home/Trash/files
fi

if command -v nautilus >/dev/null 2>&1; then
  exec nautilus "$trash_uri"
fi

if command -v gio >/dev/null 2>&1; then
  if gio open "$trash_uri"; then
    exit 0
  fi
fi

if command -v notify-send >/dev/null 2>&1; then
  notify-send --app-name=Tom "Trash" "Open Trash in Files to see what is in it." >/dev/null 2>&1 || true
fi
printf 'tom: no file manager available to open %s (%s)\n' "$trash_uri" "$trash_path" >&2
exit 1
