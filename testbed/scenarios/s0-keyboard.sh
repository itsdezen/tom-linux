#!/bin/bash
# S0 (keyboard) — Super position config, Hyprland/XKB fragment, dotfile safety.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

unset XDG_CONFIG_HOME XDG_STATE_HOME
export HOME=/home/ada
export TOM_TARGET_ROOT="$TMP/root"
CONF="$TOM_TARGET_ROOT/home/ada/.config/tom/keyboard.conf"
FRAGMENT="$TOM_TARGET_ROOT/home/ada/.local/state/tom/current/keyboard/hyprland.lua"
mkdir -p "$TOM_TARGET_ROOT"

tom() {
  "$PROJECT_ROOT/bin/tom" "$@"
}

# --- default -----------------------------------------------------------------
out=$(tom keyboard show)
assert_contains "$out" "super-position: alt (default)" "default keyboard"
assert_contains "$out" "applied: yes" "default keyboard"

# --- alt ---------------------------------------------------------------------
out=$(tom keyboard super-position --dry-run alt)
assert_contains "$out" "create $CONF" "dry-run plan"
assert_eq "$(find "$TOM_TARGET_ROOT" -mindepth 1)" "" "dry run leaves the target root empty"
tom keyboard super-position alt >/dev/null
assert_eq "$(cat "$CONF")" "super-position = alt" "keyboard.conf"
assert_eq "$(tom keyboard show --json | jq -c '[."super-position", .source, ."xkb-options", .applied]')" \
  '["alt","config",["altwin:swap_lalt_lwin"],true]' "keyboard show --json"
assert_eq "$(tom keyboard super-position --dry-run alt)" "no changes" "repeated alt"

# --- fragment behaviour ------------------------------------------------------
# Run the fragment against a stub of the Hyprland functions it uses.
LUA=$(command -v luajit || command -v lua || true)
run_fragment() { # <current kb_options> [<input devices>]: the options, then those of special devices
  TOM_INPUT_DEVICES=${2:-/dev/null} "$LUA" - "$FRAGMENT" "$1" "$PROJECT_ROOT" "${ARM:-no}" <<'EOL'
local fragment, current = arg[1], arg[2]
package.path = arg[3] .. "/?.lua"
tom = { exists = function() return arg[4] == "yes" end }
local devices = {}
hl = {
  get_config = function(key) assert(key == "input.kb_options"); return current end,
  config = function(c) current = c.input.kb_options end,
  device = function(d) devices[#devices + 1] = d.name .. "=" .. d.kb_options end,
}
dofile(fragment)
print(current)
table.sort(devices)
for _, device in ipairs(devices) do
  if not device:match("^apple%-inc") and not device:match("%-%d=") then print(device) end
end
EOL
}
if [[ -n $LUA ]]; then
  swap=altwin:swap_lalt_lwin
  assert_eq "$(run_fragment "")" "$swap" "swap on empty options"
  assert_eq "$(run_fragment "[[Empty]]")" "$swap" "swap on unset options"
  assert_eq "$(run_fragment "compose:ralt,ctrl:nocaps")" "compose:ralt,ctrl:nocaps,$swap" "swap keeps user options"
  assert_eq "$(run_fragment "$swap,compose:ralt")" "compose:ralt,$swap" "swap is not added twice"
  devices=$(mktemp)
  cat >"$devices" <<'EOL'
I: Bus=0011 Vendor=0001 Product=0001 Version=ab41
N: Name="AT Translated Set 2 keyboard"
H: Handlers=sysrq kbd leds event0

I: Bus=0005 Vendor=004c Product=029c Version=0067
N: Name="Ada's Keyboard, white"
H: Handlers=sysrq kbd event7

I: Bus=001c Vendor=05ac Product=0281 Version=0000
N: Name="Apple SPI Trackpad"
H: Handlers=mouse0 event8

I: Bus=0003 Vendor=0627 Product=0001 Version=0111
N: Name="QEMU QEMU USB Keyboard"
H: Handlers=sysrq kbd event9
EOL
  assert_eq "$(run_fragment "compose:ralt" "$devices")" "compose:ralt,$swap
ada's-keyboard--white=compose:ralt" "a Mac keyboard has Command there already"
  assert_eq "$(ARM=yes run_fragment "" "$devices")" "$swap
ada's-keyboard--white=
qemu-qemu-usb-keyboard=" "so has the one of a virtual machine on a Mac"
  rm "$devices"
else
  assert_contains "$(cat "$FRAGMENT")" 'require("config.hypr.super")' "fragment"
  skip "fragment behaviour" "no Lua interpreter"
fi

# --- user file: symlink, comments, other keys --------------------------------
mkdir -p "$TOM_TARGET_ROOT/home/ada/dotfiles"
printf '# keyboard\nsuper-position=alt # mac habit\nfuture-key = 1\n' >"$TOM_TARGET_ROOT/home/ada/dotfiles/keyboard.conf"
rm "$CONF"
ln -s ../../dotfiles/keyboard.conf "$CONF"
assert_contains "$(tom keyboard show)" "super-position: alt (config)" "hand-written keyboard.conf"
tom keyboard super-position win >/dev/null
[[ -L $CONF ]] || fail "keyboard.conf symlink was replaced"
assert_eq "$(cat "$TOM_TARGET_ROOT/home/ada/dotfiles/keyboard.conf")" \
  $'# keyboard\nsuper-position = win\nfuture-key = 1' "linked keyboard.conf"
assert_eq "$(grep -v '^--' "$FRAGMENT" || true)" "" "win clears the swap, fragment code"

# --- hand edits and apply ----------------------------------------------------
echo "super-position = alt" >"$CONF"
assert_contains "$(tom keyboard show)" "applied: no" "edited keyboard.conf"
tom keyboard apply >/dev/null
assert_contains "$(tom keyboard show)" "applied: yes" "applied keyboard.conf"

# --- validation --------------------------------------------------------------
for bad in Alt super "alt win" ""; do
  assert_cmd_fails "value '$bad' is rejected" tom keyboard super-position "$bad"
done
assert_cmd_fails "missing value is rejected" tom keyboard super-position
assert_eq "$(cat "$CONF")" "super-position = alt" "keyboard.conf after rejected values"
echo "super-position = left" >"$CONF"
assert_cmd_fails "invalid file value is reported by show" tom keyboard show
assert_cmd_fails "invalid file value is reported by apply" tom keyboard apply
tom keyboard super-position win >/dev/null
assert_eq "$(cat "$CONF")" "super-position = win" "repaired keyboard.conf"

echo
echo "Keyboard checks passed."
