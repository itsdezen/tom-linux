#!/bin/bash
# S0 (settings config helpers) — tom settings path/edit/diff/refresh on isolated
# temp HOME/XDG trees and fixture defaults roots: discovery, real paths through
# symlinks, opener seam, deterministic unified diffs and exit codes, guarded
# symlink-safe refresh with timestamped backups, missing files/defaults, docs
# invariants and the real Hyprland defaults. Offline: no real editor is opened
# and no installed files are modified.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --- files, lint and router ---------------------------------------------
for file in bin/tom-settings-path bin/tom-settings-edit bin/tom-settings-diff bin/tom-settings-refresh \
  lib/tom/config-helpers.sh; do
  assert_file "$PROJECT_ROOT/$file"
done
for file in bin/tom-settings-path bin/tom-settings-edit bin/tom-settings-diff bin/tom-settings-refresh; do
  [[ -x $file ]] || fail "$file is not executable"
done
for file in bin/tom-settings-path bin/tom-settings-edit bin/tom-settings-diff bin/tom-settings-refresh lib/tom/config-helpers.sh; do
  bash -n "$file"
done
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning bin/tom-settings-path bin/tom-settings-edit \
    bin/tom-settings-diff bin/tom-settings-refresh lib/tom/config-helpers.sh ||
    fail "config helper scripts fail shellcheck"
fi
for verb in path edit diff refresh; do
  bin/tom help settings "$verb" >/dev/null || fail "tom help settings $verb fails"
done
group_help=$(bin/tom settings)
for verb in path edit diff refresh; do
  assert_contains "$group_help" "settings $verb" "settings group help"
done
pass "config helper files, lint, router metadata and group help are present"

# --- isolated fixtures --------------------------------------------------------
HOME="$TMP/home"
XDG_CONFIG_HOME="$TMP/xdg"
XDG_STATE_HOME="$TMP/state"
export HOME XDG_CONFIG_HOME XDG_STATE_HOME
unset TOM_TARGET_ROOT TOM_CONFIG_DEFAULTS_DIR TOM_CONFIG_OPENER TOM_SETTINGS_REGISTRY
mkdir -p "$HOME" "$XDG_CONFIG_HOME/tom" "$XDG_CONFIG_HOME/hypr" "$XDG_STATE_HOME" \
  "$TMP/bin" "$TMP/dotfiles" "$TMP/defaults/tom" "$TMP/defaults/hypr/user" "$TMP/logs"

repo_tom() {
  env -u TOM_CONFIG_OPENER TOM_CONFIG_DEFAULTS_DIR="$PROJECT_ROOT/config" "$PROJECT_ROOT/bin/tom" settings "$@"
}
fixture_tom() {
  env -u TOM_CONFIG_OPENER TOM_CONFIG_DEFAULTS_DIR="$TMP/defaults" "$PROJECT_ROOT/bin/tom" settings "$@"
}
fixture_edit() {
  env TOM_CONFIG_DEFAULTS_DIR="$TMP/defaults" TOM_CONFIG_OPENER="$TMP/bin/opener" \
    OPENER_LOG="$TMP/logs/opener.log" "$PROJECT_ROOT/bin/tom" settings edit "$@"
}

# Fixture shipped defaults mirror the installed layout: tom/<file> and hypr/user/<file>.lua.
printf 'layout = us\n' >"$TMP/defaults/tom/keyboard.conf"
printf 'custom = default\n' >"$TMP/defaults/tom/custom.conf"
printf 'a = default\n' >"$TMP/defaults/tom/a.conf"
printf 'z = default\n' >"$TMP/defaults/tom/z.conf"
printf -- '-- shipped autostart\n' >"$TMP/defaults/hypr/user/autostart.lua"
printf -- '-- shipped monitors\n' >"$TMP/defaults/hypr/user/monitors.lua"
printf -- '-- shipped bindings\n' >"$TMP/defaults/hypr/user/bindings.lua"
printf -- '-- shipped looknfeel\n' >"$TMP/defaults/hypr/user/looknfeel.lua"

# Snapshot the real repository defaults; helpers must never edit them.
before_repo=$(sha256sum "$PROJECT_ROOT"/config/hypr/user/*.lua | LC_ALL=C sort)

# --- path: fallbacks, aliases, ambiguity, discovery and XDG --------------------
out=$(repo_tom path hyprland.lua)
assert_eq "$out" "$PROJECT_ROOT/config/hypr/user/hyprland.lua" "path falls back to the shipped default"
assert_eq "$(repo_tom path hyprland)" "$out" "path resolves an unambiguous name without .lua"
assert_eq "$(repo_tom path hypr/user/hyprland.lua)" "$out" "path accepts a hypr/user/ name"

status=0
out=$(repo_tom path input 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 1 "an ambiguous name exits 1"
assert_contains "$(cat "$TMP/logs/err")" "ambiguous config: input" "ambiguous name is named"
assert_contains "$(cat "$TMP/logs/err")" "tom/input.conf" "ambiguous name lists tom/input.conf"
assert_contains "$(cat "$TMP/logs/err")" "hypr/input.lua" "ambiguous name lists hypr/input.lua"

status=0
out=$(repo_tom path nope 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 1 "an unknown config exits 1"
assert_contains "$(cat "$TMP/logs/err")" "unknown config: nope" "unknown config is named"
assert_cmd_fails "path rejects unknown flags" repo_tom path --json

repo_list=$(repo_tom path)
for name in style theme shell.json keyboard.conf input.conf displays.conf updates.conf language.conf \
  hyprland.lua bindings.lua monitors.lua input.lua looknfeel.lua autostart.lua; do
  assert_contains "$repo_list" "$name" "repo config catalog"
done
assert_contains "$repo_list" $'keyboard.conf\t'"$XDG_CONFIG_HOME/tom/keyboard.conf" "missing tom config lists its user path"
assert_contains "$repo_list" $'hyprland.lua\t'"$PROJECT_ROOT/config/hypr/user/hyprland.lua" "missing hypr config lists its default path"
assert_eq "$(repo_tom path)" "$repo_list" "path list is deterministic"
names=$(printf '%s\n' "$repo_list" | cut -f1)
assert_eq "$names" "$(printf '%s\n' "$names" | LC_ALL=C sort)" "path list is sorted by name"

# User files: regular, relative symlink and absolute symlink.
printf 'layout = de\n' >"$XDG_CONFIG_HOME/tom/keyboard.conf"
printf -- '-- my hypr\n' >"$XDG_CONFIG_HOME/hypr/hyprland.lua"
printf -- '-- my bindings\n' >"$TMP/dotfiles/bindings.lua"
ln -s ../../dotfiles/bindings.lua "$XDG_CONFIG_HOME/hypr/bindings.lua"
printf 'left-handed = true\n' >"$TMP/dotfiles/input.conf"
ln -s "$TMP/dotfiles/input.conf" "$XDG_CONFIG_HOME/tom/input.conf"

assert_eq "$(repo_tom path keyboard.conf)" "$XDG_CONFIG_HOME/tom/keyboard.conf" "path keeps a regular user path"
assert_eq "$(repo_tom path bindings.lua)" "$TMP/dotfiles/bindings.lua" "path follows a relative symlink"
[[ $(repo_tom path bindings.lua) != *".."* ]] || fail "resolved path must not contain .."
assert_eq "$(repo_tom path hypr/bindings)" "$TMP/dotfiles/bindings.lua" "qualified alias follows the link"
assert_eq "$(repo_tom path input.conf)" "$TMP/dotfiles/input.conf" "path follows an absolute symlink"
assert_eq "$(repo_tom path tom/input)" "$TMP/dotfiles/input.conf" "qualified tom/input resolves input.conf"
assert_eq "$(repo_tom path monitors.lua)" "$PROJECT_ROOT/config/hypr/user/monitors.lua" "absent user file falls back to the repo default"

# XDG_CONFIG_HOME is respected; without it HOME/.config/tom is used.
assert_eq "$(env -u XDG_CONFIG_HOME TOM_CONFIG_DEFAULTS_DIR="$PROJECT_ROOT/config" "$PROJECT_ROOT/bin/tom" settings path keyboard.conf)" \
  "$HOME/.config/tom/keyboard.conf" "without XDG_CONFIG_HOME the home config path is used"
mkdir -p "$TMP/root/home/ada/.config/tom"
printf 'layout = fr\n' >"$TMP/root/home/ada/.config/tom/keyboard.conf"
assert_eq "$(env -u XDG_CONFIG_HOME -u TOM_CONFIG_DEFAULTS_DIR HOME=/home/ada TOM_TARGET_ROOT="$TMP/root" \
  "$PROJECT_ROOT/bin/tom" settings path keyboard.conf)" \
  "$TMP/root/home/ada/.config/tom/keyboard.conf" "TOM_TARGET_ROOT roots the user path"
pass "path resolves symlinks, falls back to defaults and lists fixture-discovered names"

# --- fixture-rooted discovery -------------------------------------------------
fixture_list=$(fixture_tom path)
assert_contains "$fixture_list" $'custom.conf\t'"$TMP/defaults/tom/custom.conf" "fixture root discovers tom defaults"
assert_contains "$fixture_list" $'autostart.lua\t'"$TMP/defaults/hypr/user/autostart.lua" "fixture root discovers hypr defaults"
assert_not_contains "$fixture_list" "hyprland.lua" "fixture root does not fall back to the repo defaults"
assert_eq "$(fixture_tom path custom)" "$TMP/defaults/tom/custom.conf" "unique extensionless name resolves in fixture catalog"
pass "discovered config names and defaults come from the fixture defaults root"

# --- edit: opener seam, symlinks and clear errors ------------------------------
cat >"$TMP/bin/opener" <<EOL
#!/bin/bash
printf '%s\n' "\$1" >>"\$OPENER_LOG"
exit "\${OPENER_EXIT:-0}"
EOL
chmod +x "$TMP/bin/opener"
: >"$TMP/logs/opener.log"

fixture_edit bindings.lua || fail "edit a linked config"
assert_eq "$(tail -n 1 "$TMP/logs/opener.log")" "$TMP/dotfiles/bindings.lua" "edit opens the real link target"
[[ -L $XDG_CONFIG_HOME/hypr/bindings.lua ]] || fail "edit must not replace the symlink"
fixture_edit keyboard.conf || fail "edit a regular config"
assert_eq "$(tail -n 1 "$TMP/logs/opener.log")" "$XDG_CONFIG_HOME/tom/keyboard.conf" "edit opens a regular user file"
fixture_edit tom/input.conf || fail "edit an absolute linked config"
assert_eq "$(tail -n 1 "$TMP/logs/opener.log")" "$TMP/dotfiles/input.conf" "edit opens the absolute link target"
lines_before=$(wc -l <"$TMP/logs/opener.log" | tr -d ' ')

status=0
out=$(fixture_edit monitors.lua 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 1 "edit of a missing user file exits 1"
assert_contains "$(cat "$TMP/logs/err")" "no config file for monitors.lua" "missing user file is named"
[[ ! -e $XDG_CONFIG_HOME/hypr/monitors.lua ]] || fail "edit must not create a missing config"
assert_eq "$(wc -l <"$TMP/logs/opener.log" | tr -d ' ')" "$lines_before" "missing file never invokes the opener"

ln -s "$TMP/dotfiles/missing.conf" "$XDG_CONFIG_HOME/tom/language.conf"
status=0
out=$(fixture_edit language.conf 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 1 "edit of a dangling link exits 1"
assert_contains "$(cat "$TMP/logs/err")" "config link target is missing" "dangling link is named"
assert_eq "$(wc -l <"$TMP/logs/opener.log" | tr -d ' ')" "$lines_before" "dangling link never invokes the opener"
unlink "$XDG_CONFIG_HOME/tom/language.conf"

status=0
out=$(fixture_edit nope 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 1 "edit of an unknown name exits 1"
assert_contains "$(cat "$TMP/logs/err")" "unknown config: nope" "edit names unknown configs"
assert_eq "$(wc -l <"$TMP/logs/opener.log" | tr -d ' ')" "$lines_before" "unknown config never invokes the opener"

status=0
out=$(env TOM_CONFIG_DEFAULTS_DIR="$TMP/defaults" TOM_CONFIG_OPENER="$TMP/bin/does-not-exist" \
  "$PROJECT_ROOT/bin/tom" settings edit keyboard.conf 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 1 "a missing opener path exits 1"
assert_contains "$(cat "$TMP/logs/err")" "opener is not executable" "missing opener path is named"
status=0
out=$(env TOM_CONFIG_DEFAULTS_DIR="$TMP/defaults" TOM_CONFIG_OPENER="no-such-opener-xyz" \
  "$PROJECT_ROOT/bin/tom" settings edit keyboard.conf 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 1 "a missing opener command exits 1"
assert_contains "$(cat "$TMP/logs/err")" "opener not found" "missing opener command is named"

status=0
out=$(env TOM_CONFIG_DEFAULTS_DIR="$TMP/defaults" TOM_CONFIG_OPENER="$TMP/bin/opener" \
  OPENER_LOG="$TMP/logs/opener.log" OPENER_EXIT=7 "$PROJECT_ROOT/bin/tom" settings edit keyboard.conf 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 1 "an opener failure exits 1"
assert_contains "$(cat "$TMP/logs/err")" "opener failed for" "opener failure is reported"
assert_contains "$(cat "$TMP/logs/err")" "status 7" "opener failure keeps its status"

# The default seam is xdg-open from PATH; a stub proves it is used offline.
mkdir -p "$TMP/xdgbin"
cat >"$TMP/xdgbin/xdg-open" <<EOL
#!/bin/bash
printf '%s\n' "\$1" >>"$TMP/logs/xdg-open.log"
EOL
chmod +x "$TMP/xdgbin/xdg-open"
: >"$TMP/logs/xdg-open.log"
env -u TOM_CONFIG_OPENER TOM_CONFIG_DEFAULTS_DIR="$TMP/defaults" PATH="$TMP/xdgbin:$PATH" \
  "$PROJECT_ROOT/bin/tom" settings edit keyboard.conf || fail "edit with a PATH xdg-open stub"
assert_eq "$(cat "$TMP/logs/xdg-open.log")" "$XDG_CONFIG_HOME/tom/keyboard.conf" "xdg-open receives the real user file"
pass "edit follows links through the opener seam and handles missing files and failures offline"

# --- diff: deterministic unified output and exit codes -------------------------
rc=0
out=$(fixture_tom diff keyboard.conf 2>"$TMP/logs/err") || rc=$?
assert_eq "$rc" 1 "diff exits 1 when files differ"
expected=$'--- shipped/keyboard.conf\n+++ user/keyboard.conf\n@@ -1 +1 @@\n-layout = us\n+layout = de'
assert_eq "$out" "$expected" "diff prints a deterministic unified diff with stable labels"
assert_not_contains "$out" "$TMP" "diff omits temporary paths"
[[ ! -s $TMP/logs/err ]] || fail "a differing diff must not write stderr"

rc=0
out2=$(fixture_tom diff keyboard.conf) || rc=$?
assert_eq "$rc" 1 "diff still exits 1"
assert_eq "$out2" "$out" "diff output is byte-identical on a second run"

printf -- '-- my bindings\n' >"$TMP/dotfiles/bindings.lua"
rc=0
out=$(fixture_tom diff bindings.lua 2>"$TMP/logs/err") || rc=$?
assert_eq "$rc" 1 "diff of a symlinked config exits 1"
assert_contains "$out" $'--- shipped/bindings.lua' "symlink diff shipped label"
assert_contains "$out" $'+++ user/bindings.lua' "symlink diff user label"
assert_contains "$out" $'--- shipped bindings' "symlink diff sees default content"
assert_contains "$out" $'+-- my bindings' "symlink diff sees target content"
[[ -L $XDG_CONFIG_HOME/hypr/bindings.lua ]] || fail "diff must not replace the symlink"

cp "$TMP/defaults/tom/keyboard.conf" "$XDG_CONFIG_HOME/tom/keyboard.conf"
rc=0
out=$(fixture_tom diff keyboard.conf 2>"$TMP/logs/err") || rc=$?
assert_eq "$rc" 0 "diff exits 0 when files match"
assert_eq "$out" "" "an equal diff prints nothing"
assert_eq "$(cat "$TMP/logs/err")" "" "an equal diff has no error"

printf 'layout = de\n' >"$XDG_CONFIG_HOME/tom/keyboard.conf"
status=0
out=$(fixture_tom diff monitors.lua 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 2 "diff of a missing user file exits 2"
assert_contains "$(cat "$TMP/logs/err")" "no config file for monitors.lua" "diff names the missing user file"
printf 'language = en\n' >"$XDG_CONFIG_HOME/tom/language.conf"
status=0
out=$(fixture_tom diff language.conf 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 2 "diff without a shipped default exits 2"
assert_contains "$(cat "$TMP/logs/err")" "no shipped default for language.conf" "diff names the missing default"
status=0
out=$(fixture_tom diff nope 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 2 "diff of an unknown name exits 2"
assert_contains "$(cat "$TMP/logs/err")" "unknown config: nope" "diff names the unknown config"
status=0
out=$(fixture_tom diff --bogus 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 2 "diff rejects unknown flags with exit 2"
assert_contains "$(cat "$TMP/logs/err")" "unknown argument: --bogus" "diff names the unknown argument"
status=0
out=$(fixture_tom diff a.conf b.conf 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 2 "diff rejects extra names with exit 2"
assert_contains "$(cat "$TMP/logs/err")" "usage: tom settings diff" "diff prints usage"

# Without a name only configs with both a live file and a default are compared,
# in name order.
printf 'a = mine\n' >"$XDG_CONFIG_HOME/tom/a.conf"
printf 'z = mine\n' >"$XDG_CONFIG_HOME/tom/z.conf"
rc=0
all=$(fixture_tom diff 2>"$TMP/logs/err") || rc=$?
assert_eq "$rc" 1 "diff without a name exits 1 when any config differs"
assert_contains "$all" $'--- shipped/a.conf' "all diff includes the first name"
assert_contains "$all" $'--- shipped/bindings.lua' "all diff includes a linked config"
assert_contains "$all" $'--- shipped/keyboard.conf' "all diff includes keyboard.conf"
assert_contains "$all" $'--- shipped/z.conf' "all diff includes the last name"
assert_not_contains "$all" $'--- shipped/custom.conf' "all diff skips configs with no live file"
assert_not_contains "$all" $'--- shipped/autostart.lua' "all diff skips absent hypr files"
order=$(grep '^--- shipped/' <<<"$all" | tr '\n' ' ')
assert_eq "$order" '--- shipped/a.conf --- shipped/bindings.lua --- shipped/keyboard.conf --- shipped/z.conf ' \
  "all diff is ordered by name"
rc=0
all2=$(fixture_tom diff 2>"$TMP/logs/err") || rc=$?
assert_eq "$rc" 1 "all diff still exits 1"
assert_eq "$all2" "$all" "all diff is deterministic"

# The real repository hypr default works with a modified user file.
printf -- '-- my look\n' >"$XDG_CONFIG_HOME/hypr/hyprland.lua"
rc=0
out=$(repo_tom diff hyprland.lua 2>"$TMP/logs/err") || rc=$?
assert_eq "$rc" 1 "real hypr default diff exits 1"
assert_contains "$out" $'--- shipped/hyprland.lua' "real hypr default label"
assert_contains "$out" $'+++ user/hyprland.lua' "real hypr user label"
assert_contains "$out" $'+-- my look' "real hypr default content is the shipped file"
pass "diff compares live configs and fixture defaults deterministically with standard exit codes"

# --- refresh: confirmation, dry-run, backups and symlink/dotfiles safety -------
printf '# mine\nlayout = de\n' >"$TMP/dotfiles/keyboard.conf"
unlink "$XDG_CONFIG_HOME/tom/keyboard.conf"
ln -s ../../dotfiles/keyboard.conf "$XDG_CONFIG_HOME/tom/keyboard.conf"

status=0
out=$(fixture_tom refresh keyboard.conf </dev/null 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 1 "refresh without --yes refuses non-interactively"
assert_contains "$(cat "$TMP/logs/err")" "not refreshed; add --yes to confirm" "refresh explains confirmation"
assert_eq "$(cat "$TMP/dotfiles/keyboard.conf")" $'# mine\nlayout = de' "refused refresh leaves the target alone"
[[ -z $(ls "$XDG_CONFIG_HOME/tom"/keyboard.conf.bak.* 2>/dev/null || true) ]] || fail "refused refresh must not create a backup"

out=$(fixture_tom refresh --dry-run --yes keyboard.conf)
assert_contains "$out" "would reset keyboard.conf from $TMP/defaults/tom/keyboard.conf" "refresh dry-run describes the reset"
assert_eq "$(cat "$TMP/dotfiles/keyboard.conf")" $'# mine\nlayout = de' "dry-run leaves the target alone"
[[ -z $(ls "$XDG_CONFIG_HOME/tom"/keyboard.conf.bak.* 2>/dev/null || true) ]] || fail "dry-run must not create a backup"

out=$(fixture_tom refresh --dry-run --yes custom.conf)
assert_contains "$out" "would create $XDG_CONFIG_HOME/tom/custom.conf" "refresh dry-run describes creation"
[[ ! -e $XDG_CONFIG_HOME/tom/custom.conf ]] || fail "dry-run must not create a file"

out=$(fixture_tom refresh --yes keyboard.conf)
assert_contains "$out" "refreshed keyboard.conf (backup: $XDG_CONFIG_HOME/tom/keyboard.conf.bak." "refresh reports the backup"
assert_eq "$(cat "$TMP/dotfiles/keyboard.conf")" "layout = us" "refresh writes the default through the link"
[[ -L $XDG_CONFIG_HOME/tom/keyboard.conf ]] || fail "refresh replaced a symlink"
assert_eq "$(readlink "$XDG_CONFIG_HOME/tom/keyboard.conf")" "../../dotfiles/keyboard.conf" "refresh keeps the link target"
backup=$(ls "$XDG_CONFIG_HOME/tom"/keyboard.conf.bak.*)
[[ -f $backup && ! -L $backup ]] || fail "the backup must be a regular file next to the config link"
[[ ${backup##*/} =~ ^keyboard\.conf\.bak\.[0-9]{8}-[0-9]{6}(\.[0-9]+)?$ ]] ||
  fail "backup name is not a timestamped .bak: ${backup##*/}"
assert_eq "$(cat "$backup")" $'# mine\nlayout = de' "backup holds the previous target content"
[[ -z $(find "$TMP/dotfiles" -name '*.bak.*' -print -quit) ]] || fail "the backup belongs next to the link, not in dotfiles"

out=$(fixture_tom refresh --yes keyboard.conf)
assert_eq "$out" "no changes" "refreshing an identical config changes nothing"
assert_eq "$(ls "$XDG_CONFIG_HOME/tom"/keyboard.conf.bak.* | wc -l | tr -d ' ')" 1 "no second backup when there are no changes"

# A missing user file is created from the default without a backup.
out=$(fixture_tom refresh --yes custom.conf)
assert_contains "$out" "refreshed custom.conf (created $XDG_CONFIG_HOME/tom/custom.conf)" "refresh creates a missing config"
assert_eq "$(cat "$XDG_CONFIG_HOME/tom/custom.conf")" "custom = default" "created file holds the default"
[[ -z $(ls "$XDG_CONFIG_HOME/tom"/custom.conf.bak.* 2>/dev/null || true) ]] || fail "creating a config must not create a backup"

# A dangling dotfiles link gets its target created and stays a link.
ln -s ../../dotfiles/monitors-new.lua "$XDG_CONFIG_HOME/hypr/monitors.lua"
out=$(fixture_tom refresh --yes monitors.lua)
assert_contains "$out" "refreshed monitors.lua (created " "refresh creates a dangling link's target"
[[ -L $XDG_CONFIG_HOME/hypr/monitors.lua ]] || fail "refresh replaced a dangling symlink"
assert_eq "$(cat "$TMP/dotfiles/monitors-new.lua")" "-- shipped monitors" "dangling link target gets the default"

# A regular hypr file resets with a backup next to it.
printf -- '-- my hyprland\n' >"$XDG_CONFIG_HOME/hypr/looknfeel.lua"
out=$(fixture_tom refresh --yes looknfeel.lua)
assert_contains "$out" "refreshed looknfeel.lua (backup: $XDG_CONFIG_HOME/hypr/looknfeel.lua.bak." "regular refresh reports its backup"
[[ -f $XDG_CONFIG_HOME/hypr/looknfeel.lua && ! -L $XDG_CONFIG_HOME/hypr/looknfeel.lua ]] || fail "regular refresh stays regular"
look_backup=$(ls "$XDG_CONFIG_HOME/hypr"/looknfeel.lua.bak.*)
assert_eq "$(cat "$look_backup")" "-- my hyprland" "regular backup holds the old file"
assert_eq "$(cat "$XDG_CONFIG_HOME/hypr/looknfeel.lua")" "-- shipped looknfeel" "regular refresh copies the fixture default"

# Missing shipped default, unknown name and usage errors change nothing.
status=0
out=$(fixture_tom refresh --yes language.conf 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 1 "refresh without a shipped default exits 1"
assert_contains "$(cat "$TMP/logs/err")" "no shipped default for language.conf" "refresh names the missing default"
assert_eq "$(cat "$XDG_CONFIG_HOME/tom/language.conf")" "language = en" "missing-default refresh leaves the file alone"
status=0
out=$(fixture_tom refresh --yes nope 2>"$TMP/logs/err") || status=$?
assert_eq "$status" 1 "refresh of an unknown name exits 1"
assert_contains "$(cat "$TMP/logs/err")" "unknown config: nope" "refresh names unknown configs"
assert_cmd_fails "refresh rejects unknown flags" fixture_tom refresh --bogus keyboard.conf
assert_cmd_fails "refresh without a name fails" fixture_tom refresh --yes

# Real repository defaults reset a modified hyprland.lua and leave the shipped file alone.
printf -- '-- my hypr\n' >"$XDG_CONFIG_HOME/hypr/hyprland.lua"
out=$(repo_tom refresh --yes hyprland.lua)
assert_contains "$out" "refreshed hyprland.lua (backup: $XDG_CONFIG_HOME/hypr/hyprland.lua.bak." "repo default refresh reports a backup"
assert_eq "$(cat "$XDG_CONFIG_HOME/hypr/hyprland.lua")" "$(cat "$PROJECT_ROOT/config/hypr/user/hyprland.lua")" "repo default refresh copies the shipped hypr file"
repo_backup=$(ls "$XDG_CONFIG_HOME/hypr"/hyprland.lua.bak.*)
assert_eq "$(cat "$repo_backup")" "-- my hypr" "repo default backup holds the old file"

after_repo=$(sha256sum "$PROJECT_ROOT"/config/hypr/user/*.lua | LC_ALL=C sort)
assert_eq "$after_repo" "$before_repo" "shipped repository defaults are read-only"
pass "refresh guards confirmation, follows links, writes atomic defaults and keeps timestamped backups"

pass "s0-settings-config-helpers"
