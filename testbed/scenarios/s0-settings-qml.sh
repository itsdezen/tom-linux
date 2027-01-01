#!/bin/bash
# S0 (settings QML) — the Settings window: file checks and, where PySide6 is
# available, a run against Quickshell stubs with the real tom command.
# TOM_QML_PYTHON and TOM_QML_SHOTS work as in s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

while IFS= read -r file; do
  while IFS= read -r target; do
    [[ -e shell/settings/$target ]] || fail "$file imports missing $target"
  done < <(sed -n 's/^import "\([^"]*\)".*/\1/p' "$file")
done < <(find shell/settings -name '*.qml')

# The window only draws: files and programs belong to the service, and the
# service changes files only through the tom command.
if grep -nE 'Process|execDetached|FileView|setText' shell/settings/*.qml; then
  fail "the Settings window reaches past its service"
fi
if grep -nE 'setText|\.write\(' shell/services/Settings.qml; then
  fail "Settings must write through the tom command"
fi
if grep -rnE 'Quickshell\.(Hyprland|I3)|hyprctl' shell/settings --include='*.qml'; then
  fail "Settings must not know the compositor"
fi
pass "settings files"

PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "settings run against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi

mkdir -p "$TMP/home" "$TMP/clicks/home" "$TMP/data/applications" "$TMP/bin" "$TMP/none"
for app in foot test-term firefox test-browser org.gnome.TextEditor org.gnome.Nautilus org.gnome.Loupe org.gnome.Papers org.gnome.FileRoller vlc; do
  printf '#!/bin/sh\n' >"$TMP/bin/$app"
  chmod +x "$TMP/bin/$app"
done
for entry in "foot:foot:Foot" "test-term:test-term:Test Term" \
  "firefox:firefox:Firefox" \
  "test-browser:test-browser:Test Browser" \
  "org.gnome.TextEditor:org.gnome.TextEditor:Text Editor" \
  "org.gnome.Nautilus:org.gnome.Nautilus:Files" \
  "org.gnome.Loupe:org.gnome.Loupe:Image Viewer" \
  "org.gnome.Papers:org.gnome.Papers:Document Viewer" \
  "org.gnome.FileRoller:org.gnome.FileRoller:Archive Manager" \
  "vlc:vlc:VLC"; do
  IFS=: read -r id program label <<<"$entry"
  printf '%s\n' '[Desktop Entry]' 'Type=Application' "Name=$label" "Exec=$program" >"$TMP/data/applications/$id.desktop"
done
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
# In homes of their own, so at once.
run() {
  local home=$1 script=$2
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
    HOME="$home/home" XDG_CONFIG_HOME="$home/home/.config" XDG_CONFIG_DIRS="$TMP/none" \
    XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" PATH="$TMP/bin:$PATH" \
    TOM_PATH="$PROJECT_ROOT" PYTHONDONTWRITEBYTECODE=1 \
    "$PYTHON" "shell/tests/$script.py" "$PROJECT_ROOT" "$home" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"}
}
run "$TMP/clicks" settings_clicks >"$TMP/clicks.log" 2>&1 &
clicks=$!
run "$TMP/inputs" input_sources >"$TMP/inputs.log" 2>&1 &
inputs=$!
run "$TMP" settings || fail "settings run against stubs"
wait "$clicks" || { cat "$TMP/clicks.log"; fail "settings by hand against stubs"; }
cat "$TMP/clicks.log"
wait "$inputs" || { cat "$TMP/inputs.log"; fail "input sources against stubs"; }
cat "$TMP/inputs.log"

pass "s0-settings-qml"
