#!/bin/bash
# S0 (settings mimeapps) — default apps and file associations through the
# settings engine: standard ~/.config/mimeapps.list, system defaults in XDG
# order, friendly/comments/symlink-preserving edits, reset with backup,
# validation, conflicts and config-helper paths. Isolated temp trees only.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --- files, lint and registry contract ----------------------------------------
for file in lib/tom/settings.sh lib/tom/settings-query.sh lib/tom/config-edit.sh \
  lib/tom/config-helpers.sh bin/tom-settings-set bin/tom-settings-get bin/tom-settings-reset \
  ; do
  assert_file "$PROJECT_ROOT/$file"
done
for file in lib/tom/settings.sh lib/tom/settings-query.sh lib/tom/config-edit.sh lib/tom/config-helpers.sh \
  bin/tom-settings-set bin/tom-settings-get bin/tom-settings-reset; do
  bash -n "$file"
done
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning -x lib/tom/config-edit.sh lib/tom/settings-query.sh lib/tom/settings.sh \
    lib/tom/config-helpers.sh || fail "mimeapps engine scripts fail shellcheck"
fi
REGISTRY="$PROJECT_ROOT/shell/settings/registry.json"
assert_eq "$(jq -r '[.settings[] | select(.store.format == "mimeapps") | .key] | sort | join(" ")' "$REGISTRY")" \
  "apps.archives apps.audio apps.browser apps.documents apps.editor apps.files apps.images apps.video" \
  "mimeapps settings cover defaults and common associations"
assert_eq "$(jq -r '[.settings[] | select(.store.format == "mimeapps") | .store.scope + ":" + .store.file] | unique | join(",")' "$REGISTRY")" \
  "xdg:mimeapps.list" "all mimeapps settings share the standard user file"
assert_eq "$(jq -r '.settings[] | select(.key == "apps.browser") | .store.types | join(",")' "$REGISTRY")" \
  "x-scheme-handler/http,x-scheme-handler/https,text/html,application/xhtml+xml" \
  "browser controls web links and HTML"
assert_eq "$(jq -r '.settings[] | select(.key == "apps.editor") | .store.types | join(",")' "$REGISTRY")" \
  "text/plain" "text editor controls plain text"
assert_eq "$(jq -r '.settings[] | select(.key == "apps.files") | .store.types | join(",")' "$REGISTRY")" \
  "inode/directory" "file manager controls directories"
pass "mimeapps registry entries and scripts are present and lint clean"

# --- isolated trees -----------------------------------------------------------
export HOME=/home/ada
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_STATE_HOME="$HOME/.local/state"
export TOM_TARGET_ROOT="$TMP/root"
unset XDG_CONFIG_DIRS XDG_DATA_DIRS
mkdir -p "$TOM_TARGET_ROOT/home/ada/.config" "$TOM_TARGET_ROOT/home/ada/.local/state" \
  "$TOM_TARGET_ROOT/etc/xdg" "$TOM_TARGET_ROOT/home/ada/dotfiles"
CONFIG="$TOM_TARGET_ROOT$XDG_CONFIG_HOME"
MIMEAPPS="$CONFIG/mimeapps.list"

settings() {
  "$PROJECT_ROOT/bin/tom" settings "$@"
}

# --- defaults, system file and XDG order --------------------------------------
assert_eq "$(settings get apps.browser) $(settings get apps.editor) $(settings get apps.files)" \
  "firefox.desktop org.gnome.TextEditor.desktop org.gnome.Nautilus.desktop" \
  "defaults name the base desktop apps"
assert_eq "$(settings get apps.audio)" "" "an association with no base app has no default"
assert_eq "$(settings get --json apps.browser | jq -c '[.file, .source, .value]')" \
  "[\"$MIMEAPPS\",\"default\",\"firefox.desktop\"]" "the default points at the standard user file"
settings set --dry-run apps.browser firefox.desktop >/dev/null
[[ ! -e $MIMEAPPS ]] || fail "a dry run must not create mimeapps.list"

cat >"$TOM_TARGET_ROOT/etc/xdg/mimeapps.list" <<'EOF'
# system defaults
[Default Applications]
x-scheme-handler/http=firefox.desktop
x-scheme-handler/https=firefox.desktop
text/html=firefox.desktop
inode/directory=dolphin.desktop
EOF
assert_eq "$(settings get apps.browser) $(settings get --json apps.browser | jq -r .source)" \
  "firefox.desktop default" "a system mimeapps.list supplies the system default"
assert_eq "$(settings get apps.files)" "dolphin.desktop" "another system association is read"
cat >"$TOM_TARGET_ROOT/etc/xdg/hyprland-mimeapps.list" <<'EOF'
[Default Applications]
x-scheme-handler/http=brave.desktop
EOF
assert_eq "$(env XDG_CURRENT_DESKTOP=Hyprland "$PROJECT_ROOT/bin/tom" settings get apps.browser)" \
  "brave.desktop" "a desktop-specific system list takes precedence"
rm "$TOM_TARGET_ROOT/etc/xdg/hyprland-mimeapps.list"

# --- edits keep comments, unknown lines, sections and symlinks ----------------
cat >"$TOM_TARGET_ROOT/home/ada/dotfiles/mimeapps.list" <<'EOF'
# my associations
[Added Associations]
text/plain=gedit.desktop;
not a pair

[Default Applications]
image/png=old-viewer.desktop
custom/type=keep-me.desktop
image/png=duplicate.desktop

[Removed Associations]
application/pdf=remove-me.desktop
EOF
ln -s ../dotfiles/mimeapps.list "$MIMEAPPS"
assert_eq "$(settings get apps.images)" "old-viewer.desktop" "a user association overrides the default"

settings set apps.browser firefox.desktop >/dev/null
assert_eq "$(settings get --json apps.browser | jq -r .source)" "config" "a set value comes from config"
target="$TOM_TARGET_ROOT/home/ada/dotfiles/mimeapps.list"
[[ -L $MIMEAPPS ]] || fail "setting must keep a symlinked mimeapps.list a link"
for kind in text/html application/xhtml+xml x-scheme-handler/http x-scheme-handler/https; do
  assert_eq "$(grep -cxF "$kind=firefox.desktop" "$target")" "1" "$kind is written once"
done
assert_contains "$(cat "$target")" "# my associations" "comments stay"
assert_contains "$(cat "$target")" $'[Added Associations]\ntext/plain=gedit.desktop;' "other sections stay"
assert_contains "$(cat "$target")" "not a pair" "unknown lines stay"
assert_contains "$(cat "$target")" "custom/type=keep-me.desktop" "custom types stay"
assert_contains "$(cat "$target")" "image/png=old-viewer.desktop" "other associations stay"
assert_contains "$(cat "$target")" "[Removed Associations]" "later sections stay"

settings set apps.images org.gnome.Loupe.desktop >/dev/null
assert_eq "$(settings get apps.images)" "org.gnome.Loupe.desktop" "image association reads back"
assert_eq "$(grep -cxF "image/png=org.gnome.Loupe.desktop" "$target")" "1" "existing image line is replaced"
assert_not_contains "$(cat "$target")" "image/png=duplicate.desktop" "duplicates for a type are collapsed"
assert_eq "$(grep -cxF "image/jpeg=org.gnome.Loupe.desktop" "$target")" "1" "missing image types are added"
assert_contains "$(cat "$target")" "custom/type=keep-me.desktop" "other lines survive a second edit"

settings set apps.audio vlc.desktop >/dev/null
assert_eq "$(settings get --json apps.audio | jq -c '[.value, .source, .default]')" \
  '["vlc.desktop","config",null]' "audio can be chosen and has no concrete default"
assert_eq "$(settings get apps.video)" "" "video is still unset"
settings set apps.video vlc.desktop >/dev/null
assert_eq "$(grep -cxF "video/mp4=vlc.desktop" "$target")" "1" "video association writes its types"

# A hand edit with spaces and a fallback list reads the first entry.
sed -i 's/^x-scheme-handler\/http=firefox.desktop$/x-scheme-handler\/http = firefox.desktop; backup.desktop/' "$target"
# The first line of the group wins; text/html still says firefox, so write one only for http.
if grep -qF "x-scheme-handler/http=firefox.desktop" "$target"; then
  awk 'BEGIN { drop = 1 } {
    if ($0 == "x-scheme-handler/http=firefox.desktop") next
    print
  }' "$target" >"$target.new" && mv "$target.new" "$target"
fi
assert_eq "$(settings get apps.browser)" "firefox.desktop" "spaces and semicolon lists in mimeapps read the first entry"

# --- reset one key and the page, with backups --------------------------------
settings reset apps.browser >/dev/null
assert_eq "$(settings get apps.browser)" "firefox.desktop" "resetting returns to the system default"
assert_eq "$(settings get --json apps.browser | jq -r .source)" "default" "the reset value is a default"
assert_not_contains "$(cat "$target")" "x-scheme-handler/http" "reset removes the user entries for that group"
assert_not_contains "$(cat "$target")" "text/html=" "reset removes all its web types"
assert_contains "$(cat "$target")" "image/jpeg=org.gnome.Loupe.desktop" "reset keeps other associations"
assert_contains "$(cat "$target")" "custom/type=keep-me.desktop" "reset keeps unrelated lines"
[[ -L $MIMEAPPS ]] || fail "reset keeps the symlink"

settings set apps.terminal test-term >/dev/null
settings reset --yes --page apps >/dev/null
assert_eq "$(settings get apps.terminal) $(settings get apps.images) $(settings get apps.audio)" \
  "foot org.gnome.Loupe.desktop " "a page reset returns terminal and associations to defaults"
assert_eq "$(settings get --json apps.images | jq -r .source)" "default" "image association is a default again"
[[ -L $MIMEAPPS ]] || fail "a page reset keeps mimeapps.list a symlink"
assert_eq "$(ls "$CONFIG"/mimeapps.list.bak.* 2>/dev/null | wc -l | tr -d ' ')" "1" "a page reset backs up mimeapps.list"
assert_eq "$(ls "$CONFIG"/tom/shell.json.bak.* 2>/dev/null | wc -l | tr -d ' ')" "1" "a page reset backs up shell.json"
assert_contains "$(cat "$target")" "# my associations" "page reset keeps comments"
assert_not_contains "$(cat "$target")" "image/jpeg=" "page reset removes changed association lines"
assert_not_contains "$(cat "$target")" "x-scheme-handler/http" "page reset removes changed web lines"

# --- validation, revisions and config helper paths ----------------------------
before=$(cat "$target")
while IFS='|' read -r key bad; do
  assert_cmd_fails "$key rejects '$bad'" settings set "$key" "$bad"
done <<'ROWS'
apps.browser|nope
apps.browser|bad name.desktop
apps.editor|../evil.desktop
apps.audio|
ROWS
assert_eq "$(cat "$target")" "$before" "rejected values write nothing"

revision=$(settings get --json apps.browser | jq -r .revision)
settings set --if-revision "$revision" apps.browser test-browser.desktop >/dev/null
status=0
settings set --if-revision "$revision" apps.browser firefox.desktop 2>/dev/null || status=$?
assert_eq "$status" 3 "a stale revision is refused"
assert_eq "$(settings get apps.browser)" "test-browser.desktop" "the newer value stays"

assert_eq "$(settings path mimeapps.list)" "$target" "config helper follows the mimeapps list to its real path"
assert_eq "$(settings path xdg/mimeapps.list)" "$target" "the xdg scope is explicit"
assert_contains "$(settings path)" $'mimeapps.list\t'"$target" "config helper lists mimeapps.list"

pass "s0-settings-mimeapps"
