#!/bin/bash
# S0 (shell entries) — the scan that keeps ghost apps out of the launcher.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/user/applications/kde" "$TMP/system/applications"

for program in good "with space"; do
  printf '#!/bin/sh\n' >"$TMP/bin/$program"
  chmod +x "$TMP/bin/$program"
done

entry() { # <user|system>/<name> <line>...
  local file="$TMP/${1%%/*}/applications/${1#*/}.desktop"
  shift
  printf '%s\n' '# comment' '[Desktop Entry]' 'Type=Application' 'Name=Test' "$@" >"$file"
}
scan() {
  PATH="$TMP/bin:$PATH" XDG_DATA_HOME="$TMP/user" XDG_DATA_DIRS="$TMP/system:$TMP/missing" \
    XDG_CURRENT_DESKTOP="${1:-Hyprland}" bash "$PROJECT_ROOT/shell/services/desktop-entries.sh"
}

entry system/plain 'Exec=good %U'
entry system/foot 'Exec=good' 'Name=Foot'
entry system/footclient 'Exec=good' 'Name=Foot Client'
entry system/foot-server 'Exec=good' 'Name=Foot Server'
entry system/absolute "Exec=$TMP/bin/good"
entry system/quoted "Exec=\"$TMP/bin/with space\" --new"
entry system/env 'Exec=env LANG=C good'
entry system/spaces 'Exec = good' 'TryExec = good'
entry system/action 'Exec=good' '[Desktop Action new]' 'Exec=missing-program' 'NoDisplay=true'
entry user/kde/nested 'Exec=good'
entry system/here 'Exec=good' 'OnlyShowIn=GNOME;Hyprland;'

entry system/ghost 'Exec=missing-program'
entry system/ghost-path 'Exec=/opt/removed/app'
entry system/ghost-try 'Exec=good' 'TryExec=missing-program'
entry system/no-exec
entry system/elsewhere 'Exec=good' 'OnlyShowIn=GNOME;'
entry system/not-here 'Exec=good' 'NotShowIn=Hyprland;'
entry system/no-display 'Exec=good' 'NoDisplay=true'
printf '%s\n' '[Desktop Entry]' 'Type=Link' 'Exec=good' >"$TMP/system/applications/link.desktop"
# The user's copy hides the system's entry.
entry system/overridden 'Exec=good'
entry user/overridden 'Exec=good' 'Hidden=true'

assert_eq "$(scan | sort | tr '\n' ' ')" "absolute action env foot here kde-nested plain quoted spaces " "startable entries; Foot helper entries are hidden"
assert_contains "$(scan GNOME)" "elsewhere" "OnlyShowIn on its own desktop"

rm "$TMP/bin/good"
assert_eq "$(scan)" "quoted" "entries of a removed program"

# --- dock places: XDG Trash state and recent Downloads ------------------------
bash -n "$PROJECT_ROOT/shell/services/dock-places.sh"
DOCK="$TMP/dock"
mkdir -p "$DOCK/home" "$DOCK/data" "$DOCK/config"
dock_places() {
  env HOME="$DOCK/home" "$@" bash "$PROJECT_ROOT/shell/services/dock-places.sh" --once
}
places() { # <env...>
  dock_places "$@"
}
IFS=$'\t' read -r -a fields <<<"$(places XDG_DATA_HOME="$DOCK/data" XDG_CONFIG_HOME="$DOCK/config")"
assert_eq "${fields[0]} ${fields[1]}" "T 0" "an absent Trash is empty"
assert_eq "${fields[2]}" "$DOCK/data/Trash/files" "Trash follows XDG_DATA_HOME"
assert_eq "${fields[3]}" "$DOCK/home/Downloads" "Downloads defaults to ~/Downloads"
mkdir -p "$DOCK/data/Trash/files" "$DOCK/home/Downloads"
touch "$DOCK/data/Trash/files/gone.txt"
for minute in 01 02 03 04 05 06 07 08 09 10; do
  touch -t "2026010100${minute}" "$DOCK/home/Downloads/file$minute.txt"
done
line=$(places XDG_DATA_HOME="$DOCK/data" XDG_CONFIG_HOME="$DOCK/config")
IFS=$'\t' read -r -a fields <<<"$line"
assert_eq "${fields[0]} ${fields[1]}" "T 1" "a file in Trash makes it full"
assert_eq "${fields[4]}" "file10.txt" "the newest download comes first"
assert_eq "${fields[11]}" "file03.txt" "and only the newest eight are listed"
assert_eq "${#fields[@]}" 12 "the line ends after eight names"
mkdir -p "$DOCK/config" "$DOCK/home/Tải xuống"
printf 'XDG_DOWNLOAD_DIR="$HOME/Tải xuống"\n' >"$DOCK/config/user-dirs.dirs"
touch "$DOCK/home/Tải xuống/custom.bin"
line=$(places XDG_DATA_HOME="$DOCK/data" XDG_CONFIG_HOME="$DOCK/config")
IFS=$'\t' read -r -a fields <<<"$line"
assert_eq "${fields[3]}" "$DOCK/home/Tải xuống" "user-dirs.dirs chooses Downloads"
assert_eq "${fields[4]}" "custom.bin" "and its files are listed"
rm "$DOCK/data/Trash/files/gone.txt"
assert_eq "$(places XDG_DATA_HOME="$DOCK/data" XDG_CONFIG_HOME="$DOCK/config" | cut -f2)" "0" "an emptied Trash is empty again"

pass "s0-shell-entries"
