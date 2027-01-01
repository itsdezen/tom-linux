#!/bin/bash
# S0 (style) — style pack contract, switching, theme preservation.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

unset XDG_CONFIG_HOME XDG_STATE_HOME TOM_THEMES_DIR TOM_STYLES_DIR
export HOME=/home/ada
export TOM_TARGET_ROOT="$TMP/root"
CONFIG="$TOM_TARGET_ROOT/home/ada/.config"
CURRENT="$TOM_TARGET_ROOT/home/ada/.local/state/tom/current"
mkdir -p "$TOM_TARGET_ROOT"

tom() {
  "$PROJECT_ROOT/bin/tom" "$@"
}

# --- contract ----------------------------------------------------------------
assert_eq "$(tom style list --json | jq -r '.[] | "\(.id) \(.active)"')" \
  $'classic true\nsleek false' "style list --json"
for id in classic sleek; do
  theme=$(tom style show "$id" --json | jq -r .defaults.theme)
  assert_file "$PROJECT_ROOT/themes/$theme/theme.json"
done

assert_eq "$(tom style list --json | jq -r '.[].colors.background')" \
  "$(jq -r .colors.background "$PROJECT_ROOT"/themes/{tom-dark,tom-light}/theme.json)" "each style is listed with the colors it brings"

# --- no theme chosen: the style default applies but is not recorded ----------
out=$(tom style set --dry-run sleek)
assert_contains "$out" "create $CONFIG/tom/style" "dry-run plan"
assert_eq "$(find "$TOM_TARGET_ROOT" -mindepth 1)" "" "dry run leaves the target root empty"
assert_eq "$(tom style set sleek)" "style: sleek (theme: tom-light)" "style set output"
assert_eq "$(cat "$CONFIG/tom/style")" "sleek" "style selection file"
[[ ! -e $CONFIG/tom/theme ]] || fail "style set recorded a theme the user did not choose"
pass "style set does not record a theme choice"

# --- a chosen theme survives style changes -----------------------------------
tom theme set tom-dark >/dev/null
assert_eq "$(tom style set classic)" "style: classic (theme: tom-dark)" "classic keeps the theme, output"
colors=$(cat "$CURRENT/theme/foot.ini" "$CURRENT/theme/gtk.css" "$CURRENT/theme/theme.json")
assert_contains "$(cat "$CURRENT/style/hyprland.lua")" "rounding = 20," "classic window presentation"
assert_not_contains "$(cat "$CONFIG/gtk-4.0/settings.ini")" "gtk-decoration-layout" "classic GTK settings leave window controls to the toolkit"

tom style set sleek >/dev/null
assert_eq "$(cat "$CONFIG/tom/theme")" "tom-dark" "theme selection after style change"
assert_eq "$(cat "$CURRENT/theme/foot.ini" "$CURRENT/theme/gtk.css" "$CURRENT/theme/theme.json")" "$colors" \
  "theme state after style change"
assert_eq "$(jq -r .id "$CURRENT/style/style.json")" "sleek" "style state"
out=$(cat "$CURRENT/style/hyprland.lua")
assert_contains "$out" "rounding = 20," "sleek window presentation"
assert_not_contains "$(cat "$CONFIG/gtk-4.0/settings.ini")" "gtk-decoration-layout" "sleek GTK settings leave window controls to the toolkit"
# Appearance only: a style must not touch window management.
for word in hl.bind window_rule layout exec; do
  assert_not_contains "$(grep -v '^--' <<<"$out")" "$word" "sleek Hyprland fragment"
done
assert_eq "$(tom style set --dry-run sleek)" "no changes" "repeated style set"

# --- symlinked selection -----------------------------------------------------
mkdir -p "$TOM_TARGET_ROOT/home/ada/dotfiles"
mv "$CONFIG/tom/style" "$TOM_TARGET_ROOT/home/ada/dotfiles/style"
ln -s ../../dotfiles/style "$CONFIG/tom/style"
tom style set classic >/dev/null
[[ -L $CONFIG/tom/style ]] || fail "style symlink was replaced"
assert_eq "$(cat "$TOM_TARGET_ROOT/home/ada/dotfiles/style")" "classic" "linked style selection"

# --- rejected input and recovery ---------------------------------------------
assert_cmd_fails "unknown style is rejected" tom style set nope
assert_cmd_fails "schema directory is not a style" tom style set schema
assert_eq "$(cat "$CONFIG/tom/style")" "classic" "style after rejected input"

mkdir -p "$TMP/styles/odd"
jq '.id = "odd" | .window.compositor = "other"' "$PROJECT_ROOT/styles/sleek/style.json" >"$TMP/styles/odd/style.json"
out=$(TOM_STYLES_DIR="$TMP/styles" tom style set odd 2>&1) && fail "unknown manifest key was accepted"
assert_contains "$out" "manifest.window: unknown property compositor" "style error"

# Two broken selections must not block each other's repair.
echo gone >"$CONFIG/tom/theme"
echo gone >"$CONFIG/tom/style"
assert_cmd_fails "apply reports a broken selection" tom theme apply
out=$(tom style set sleek 2>&1)
assert_contains "$out" "selected theme 'gone' is not usable" "style set warning"
assert_contains "$out" "style: sleek (theme: tom-light)" "style set recovery"
tom theme set tom-dark >/dev/null
assert_contains "$(tom theme apply)" "theme: tom-dark, style: sleek" "apply after recovery"

echo
echo "Style checks passed."
