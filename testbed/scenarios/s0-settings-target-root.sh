#!/bin/bash
# S0 (settings target root) — tom settings path/edit/diff/refresh with
# TOM_TARGET_ROOT set and read-only staged shipped defaults outside that root:
# diff/refresh must read shipped defaults without writable containment while
# user paths stay confined, symlink/dotfiles writes stay safe, and escapes,
# missing defaults and backups behave as documented. Isolated temp roots only.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --- files, lint and router ---------------------------------------------
for file in bin/tom-settings-path bin/tom-settings-edit bin/tom-settings-diff \
  bin/tom-settings-refresh lib/tom/config-helpers.sh; do
  assert_file "$PROJECT_ROOT/$file"
done
for file in bin/tom-settings-path bin/tom-settings-edit bin/tom-settings-diff bin/tom-settings-refresh; do
  [[ -x $file ]] || fail "$file is not executable"
done
for file in bin/tom-settings-path bin/tom-settings-edit bin/tom-settings-diff bin/tom-settings-refresh lib/tom/config-helpers.sh; do
  bash -n "$file"
done
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning bin/tom-settings-path bin/tom-settings-edit \
    bin/tom-settings-diff bin/tom-settings-refresh lib/tom/config-helpers.sh ||
    fail "target-root config helper scripts fail shellcheck"
fi
for verb in path edit diff refresh; do
  bin/tom help settings "$verb" >/dev/null || fail "tom help settings $verb fails"
done
assert_contains "$(bin/tom help settings diff)" "shipped default" "settings diff help"
assert_contains "$(bin/tom help settings refresh)" "shipped default" "settings refresh help"
pass "target-root config helper files, shellcheck and router help are present and clean"

# --- fixture tree: staged defaults outside target root ------------------------
HOME_DIR=/home/ada
STAGED="$TMP/staged/usr/share/tom/config"
TARGET="$TMP/target"
USER_CONFIG="$TARGET$HOME_DIR/.config"
mkdir -p "$STAGED/tom" "$STAGED/hypr/user" \
  "$USER_CONFIG/tom" "$USER_CONFIG/hypr" \
  "$TARGET$HOME_DIR/.local/state" "$TARGET$HOME_DIR/dotfiles" \
  "$TMP/outside" "$TMP/bin" "$TMP/outside-dir"

printf 'layout = us\n' >"$STAGED/tom/keyboard.conf"
printf 'left-handed = false\n' >"$STAGED/tom/input.conf"
printf 'custom = default\n' >"$STAGED/tom/custom.conf"
printf 'a = default\n' >"$STAGED/tom/a.conf"
printf 'z = default\n' >"$STAGED/tom/z.conf"
printf -- '-- shipped hyprland\n' >"$STAGED/hypr/user/hyprland.lua"
printf -- '-- shipped bindings\n' >"$STAGED/hypr/user/bindings.lua"
printf -- '-- shipped monitors\n' >"$STAGED/hypr/user/monitors.lua"
ln -s hyprland.lua "$STAGED/hypr/user/aliased.lua"
ln -s "$STAGED/hypr/user/hyprland.lua" "$STAGED/hypr/user/absolute.lua"

printf 'outside secret\n' >"$TMP/outside/outside.txt"
printf 'outside config\n' >"$TMP/outside-dir/keyboard.conf"

cat >"$TMP/tree.py" <<'PY'
import hashlib
import os
import sys
from pathlib import Path

root = Path(sys.argv[1])
for path in sorted(root.rglob("*")):
    rel = path.relative_to(root).as_posix()
    if path.is_symlink():
        print(f"L {rel} -> {os.readlink(path)}")
    elif path.is_dir():
        print(f"D {rel}")
    else:
        print(f"F {rel} {hashlib.sha256(path.read_bytes()).hexdigest()}")
PY
tree_digest() { python3 "$TMP/tree.py" "$1"; }

staged_before=$(tree_digest "$STAGED")
outside_before=$(tree_digest "$TMP/outside")

run_target() {
  local root=$1
  shift
  env -i PATH="$PATH" HOME="$HOME_DIR" XDG_CONFIG_HOME="$HOME_DIR/.config" \
    XDG_STATE_HOME="$HOME_DIR/.local/state" TOM_TARGET_ROOT="$root" \
    TOM_CONFIG_DEFAULTS_DIR="$STAGED" LC_ALL=C PYTHONDONTWRITEBYTECODE=1 \
    "$PROJECT_ROOT/bin/tom" settings "$@"
}
run_root() { run_target "$TARGET" "$@"; }

# --- path: shipped defaults outside root, user paths inside root --------------
assert_eq "$(run_root path hyprland.lua)" "$STAGED/hypr/user/hyprland.lua" \
  "missing user hypr file resolves to the staged shipped default outside target root"
assert_eq "$(run_root path language.conf)" "$USER_CONFIG/tom/language.conf" \
  "missing config without a default resolves to the target-root user path"

printf 'layout = de\n' >"$USER_CONFIG/tom/keyboard.conf"
printf -- '-- user hyprland\n' >"$USER_CONFIG/hypr/hyprland.lua"
printf -- '-- user bindings\n' >"$TARGET$HOME_DIR/dotfiles/bindings.lua"
ln -s ../../dotfiles/bindings.lua "$USER_CONFIG/hypr/bindings.lua"
printf 'left-handed = true\n' >"$TARGET$HOME_DIR/dotfiles/input.conf"
ln -s /home/ada/dotfiles/input.conf "$USER_CONFIG/tom/input.conf"
printf 'a = mine\n' >"$USER_CONFIG/tom/a.conf"
printf 'z = mine\n' >"$USER_CONFIG/tom/z.conf"

assert_eq "$(run_root path keyboard.conf)" "$USER_CONFIG/tom/keyboard.conf" \
  "path keeps a regular user file inside the target root"
assert_eq "$(run_root path bindings.lua)" "$TARGET$HOME_DIR/dotfiles/bindings.lua" \
  "path follows a relative dotfiles symlink inside the target root"
assert_eq "$(run_root path input.conf)" "$TARGET$HOME_DIR/dotfiles/input.conf" \
  "path follows an absolute dotfiles symlink interpreted inside the target root"
pass "path resolves staged defaults outside the root and symlinked user files inside it"

# --- diff: staged defaults outside target root ---------------------------------
target_before=$(tree_digest "$TARGET")
rc=0
out=$(run_root diff hyprland.lua 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "diff under target root exits 1 when staged default and user differ"
assert_contains "$out" "--- shipped/hyprland.lua" "target-root diff shipped label"
assert_contains "$out" "+++ user/hyprland.lua" "target-root diff user label"
assert_contains "$out" "--- shipped hyprland" "target-root diff reads staged default outside root"
[[ -z $(cat "$TMP/err") ]] || fail "target-root diff wrote unexpected stderr: $(cat "$TMP/err")"
assert_eq "$(tree_digest "$TARGET")" "$target_before" "diff does not write the target root"

rc=0
out=$(run_root diff bindings.lua 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "diff of a relative symlink under target root exits 1"
assert_contains "$out" "+-- user bindings" "target-root diff follows the relative symlink"
[[ -L $USER_CONFIG/hypr/bindings.lua ]] || fail "diff replaced the relative symlink"

rc=0
out=$(run_root diff input.conf 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "diff of an absolute symlink under target root exits 1"
assert_contains "$out" "+left-handed = true" "target-root diff follows the absolute symlink"
[[ -L $USER_CONFIG/tom/input.conf ]] || fail "diff replaced the absolute symlink"

# Without a name all live configs with both user file and default are compared in
# name order; missing user files and defaults without files are skipped.
rc=0
all=$(run_root diff 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "all-config diff under target root exits 1"
order=$(grep '^--- shipped/' <<<"$all" | tr '\n' ' ')
assert_eq "$order" '--- shipped/a.conf --- shipped/bindings.lua --- shipped/hyprland.lua --- shipped/input.conf --- shipped/keyboard.conf --- shipped/z.conf ' \
  "target-root all-config diff is ordered by name"
assert_not_contains "$all" "custom.conf" "all-config diff skips absent user files"
assert_not_contains "$all" "language.conf" "all-config diff skips configs without defaults"
rc=0
all2=$(run_root diff 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "repeated all-config diff still exits 1"
assert_eq "$all2" "$all" "target-root all-config diff is deterministic"

# Equal files produce no output and exit 0.
cp "$STAGED/tom/a.conf" "$USER_CONFIG/tom/a.conf"
rc=0
out=$(run_root diff a.conf 2>"$TMP/err") || rc=$?
assert_eq "$rc" 0 "diff exits 0 when user file equals staged default outside root"
assert_eq "$out" "" "equal target-root diff prints nothing"
assert_eq "$(cat "$TMP/err")" "" "equal target-root diff has no error"
printf 'a = mine\n' >"$USER_CONFIG/tom/a.conf"

# Missing user file, dangling link and missing default fail with exit 2.
rc=0
out=$(run_root diff custom.conf 2>"$TMP/err") || rc=$?
assert_eq "$rc" 2 "diff of a missing user file exits 2 under target root"
assert_contains "$(cat "$TMP/err")" "no config file for custom.conf" "missing target-root user file is named"
ln -s ../../dotfiles/monitors-new.lua "$USER_CONFIG/hypr/monitors.lua"
rc=0
out=$(run_root diff monitors.lua 2>"$TMP/err") || rc=$?
assert_eq "$rc" 2 "diff of a dangling symlink exits 2 under target root"
assert_contains "$(cat "$TMP/err")" "config link target is missing" "dangling target-root link is named"
unlink "$USER_CONFIG/hypr/monitors.lua"
printf 'layout = vi\n' >"$USER_CONFIG/tom/language.conf"
rc=0
out=$(run_root diff language.conf 2>"$TMP/err") || rc=$?
assert_eq "$rc" 2 "diff without a staged default exits 2 under target root"
assert_contains "$(cat "$TMP/err")" "no shipped default for language.conf" "missing staged default is named"
rc=0
out=$(run_root diff nope 2>"$TMP/err") || rc=$?
assert_eq "$rc" 2 "diff of an unknown name exits 2 under target root"
assert_contains "$(cat "$TMP/err")" "unknown config: nope" "unknown target-root config is named"
rc=0
out=$(run_root diff --bogus 2>"$TMP/err") || rc=$?
assert_eq "$rc" 2 "diff rejects an unknown flag under target root"
assert_contains "$(cat "$TMP/err")" "unknown argument: --bogus" "target-root diff flag error"

# Shipped defaults that are relative and absolute symlinks resolve on the host
# filesystem, not inside TOM_TARGET_ROOT.
printf -- '-- user aliased\n' >"$USER_CONFIG/hypr/aliased.lua"
rc=0
out=$(run_root diff aliased.lua 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "diff with a relative symlink shipped default exits 1"
assert_contains "$out" "+-- user aliased" "relative default symlink diff sees user file"
assert_contains "$out" "--- shipped hyprland" "relative default symlink diff sees staged default target"
printf -- '-- user absolute\n' >"$USER_CONFIG/hypr/absolute.lua"
rc=0
out=$(run_root diff absolute.lua 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "diff with an absolute symlink shipped default exits 1"
assert_contains "$out" "+-- user absolute" "absolute default symlink diff sees user file"
assert_contains "$out" "--- shipped hyprland" "absolute default symlink diff sees staged default target"
pass "diff reads staged defaults outside the target root, follows default/user links and keeps exit codes"

# --- refresh: guarded writes confined to target root with backups -------------
rc=0
out=$(run_root refresh keyboard.conf </dev/null 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "refresh without --yes refuses non-interactively under target root"
assert_contains "$(cat "$TMP/err")" "not refreshed; add --yes to confirm" "target-root refresh explains confirmation"
assert_eq "$(cat "$USER_CONFIG/tom/keyboard.conf")" "layout = de" "refused target-root refresh leaves user file alone"
[[ -z $(find "$USER_CONFIG/tom" -name 'keyboard.conf.bak.*' -print -quit) ]] ||
  fail "refused target-root refresh created a backup"

out=$(run_root refresh --dry-run --yes keyboard.conf)
assert_contains "$out" "would reset keyboard.conf from $STAGED/tom/keyboard.conf" \
  "target-root refresh dry-run names staged default outside root"
assert_eq "$(cat "$USER_CONFIG/tom/keyboard.conf")" "layout = de" "dry-run leaves target-root user file alone"
[[ -z $(find "$USER_CONFIG/tom" -name 'keyboard.conf.bak.*' -print -quit) ]] ||
  fail "dry-run created a backup"

out=$(run_root refresh --yes keyboard.conf)
assert_contains "$out" "refreshed keyboard.conf (backup: $USER_CONFIG/tom/keyboard.conf.bak." \
  "target-root refresh reports the backup path"
assert_eq "$(cat "$USER_CONFIG/tom/keyboard.conf")" "layout = us" "refresh writes staged default bytes into target root"
[[ ! -L $USER_CONFIG/tom/keyboard.conf ]] || fail "refresh made a regular user file a symlink"
backup=$(find "$USER_CONFIG/tom" -name 'keyboard.conf.bak.*' -type f | head -n 1)
[[ -n $backup && -f $backup ]] || fail "refresh did not keep a timestamped backup in the target root"
[[ ${backup##*/} =~ ^keyboard\.conf\.bak\.[0-9]{8}-[0-9]{6}(\.[0-9]+)?$ ]] ||
  fail "target-root backup has an unexpected name: ${backup##*/}"
assert_eq "$(cat "$backup")" "layout = de" "target-root backup holds prior user content"

out=$(run_root refresh --yes keyboard.conf)
assert_eq "$out" "no changes" "refreshing an equal target-root file changes nothing"
assert_eq "$(find "$USER_CONFIG/tom" -name 'keyboard.conf.bak.*' -type f | wc -l | tr -d ' ')" 1 \
  "no second target-root backup when unchanged"

out=$(run_root refresh --dry-run --yes custom.conf)
assert_contains "$out" "would create $USER_CONFIG/tom/custom.conf from $STAGED/tom/custom.conf" \
  "target-root refresh dry-run describes creation from outside default"
[[ ! -e $USER_CONFIG/tom/custom.conf ]] || fail "dry-run refresh created a missing file"
out=$(run_root refresh --yes custom.conf)
assert_contains "$out" "refreshed custom.conf (created $USER_CONFIG/tom/custom.conf)" \
  "target-root refresh creates a missing user file"
assert_eq "$(cat "$USER_CONFIG/tom/custom.conf")" "custom = default" "created target-root file holds staged default"
[[ -z $(find "$USER_CONFIG/tom" -name 'custom.conf.bak.*' -print -quit) ]] ||
  fail "creating a target-root config created a backup"

# Relative symlink: the link stays, its target under the root receives the bytes,
# and the backup sits next to the link in the config tree.
out=$(run_root refresh --yes bindings.lua)
assert_contains "$out" "refreshed bindings.lua (backup: $USER_CONFIG/hypr/bindings.lua.bak." \
  "relative symlink refresh reports backup next to link"
[[ -L $USER_CONFIG/hypr/bindings.lua ]] || fail "refresh replaced the relative symlink"
assert_eq "$(readlink "$USER_CONFIG/hypr/bindings.lua")" "../../dotfiles/bindings.lua" \
  "refresh keeps the relative link target"
assert_eq "$(cat "$TARGET$HOME_DIR/dotfiles/bindings.lua")" "-- shipped bindings" \
  "refresh writes staged default through the relative symlink into the root"
[[ -z $(find "$TARGET$HOME_DIR/dotfiles" -name '*.bak.*' -print -quit) ]] ||
  fail "target-root backup was placed inside dotfiles"

# Absolute symlink inside the target root: resolved as the booted system sees it.
out=$(run_root refresh --yes input.conf)
assert_contains "$out" "refreshed input.conf (backup: $USER_CONFIG/tom/input.conf.bak." \
  "absolute symlink refresh reports backup next to link"
[[ -L $USER_CONFIG/tom/input.conf ]] || fail "refresh replaced the absolute symlink"
assert_eq "$(readlink "$USER_CONFIG/tom/input.conf")" "/home/ada/dotfiles/input.conf" \
  "refresh keeps the absolute link target"
assert_eq "$(cat "$TARGET$HOME_DIR/dotfiles/input.conf")" "left-handed = false" \
  "refresh writes through an absolute symlink inside the target root"

# Dangling relative link under the root gets its target created and stays a link.
ln -s ../../dotfiles/monitors-new.lua "$USER_CONFIG/hypr/monitors.lua"
out=$(run_root refresh --yes monitors.lua)
assert_contains "$out" "refreshed monitors.lua (created $USER_CONFIG/hypr/monitors.lua)" \
  "target-root refresh creates a dangling link target"
[[ -L $USER_CONFIG/hypr/monitors.lua ]] || fail "refresh replaced a dangling symlink"
assert_eq "$(cat "$TARGET$HOME_DIR/dotfiles/monitors-new.lua")" "-- shipped monitors" \
  "dangling target-root link target receives the staged default"

# Default symlinks outside the root work for refresh as read-only sources too.
out=$(run_root refresh --yes aliased.lua)
assert_contains "$out" "refreshed aliased.lua (backup: $USER_CONFIG/hypr/aliased.lua.bak." \
  "refresh with relative symlink default works"
assert_eq "$(cat "$USER_CONFIG/hypr/aliased.lua")" "-- shipped hyprland" \
  "refresh copies the relative default symlink target"
out=$(run_root refresh --yes absolute.lua)
assert_contains "$out" "refreshed absolute.lua (backup: $USER_CONFIG/hypr/absolute.lua.bak." \
  "refresh with absolute symlink default works"
assert_eq "$(cat "$USER_CONFIG/hypr/absolute.lua")" "-- shipped hyprland" \
  "refresh copies the absolute default symlink target"

# Missing default, unknown name and bad usage leave user files untouched.
printf 'layout = vi\n' >"$USER_CONFIG/tom/language.conf"
rc=0
out=$(run_root refresh --yes language.conf 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "refresh without staged default exits 1 under target root"
assert_contains "$(cat "$TMP/err")" "no shipped default for language.conf" "target-root missing default error"
assert_eq "$(cat "$USER_CONFIG/tom/language.conf")" "layout = vi" "missing-default refresh leaves target-root user file alone"
rc=0
out=$(run_root refresh --yes nope 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "refresh of an unknown name exits 1 under target root"
assert_contains "$(cat "$TMP/err")" "unknown config: nope" "unknown target-root refresh config is named"
if run_root refresh --bogus keyboard.conf >/dev/null 2>&1; then
  fail "refresh rejects unknown flags under target root"
fi
if run_root refresh --yes >/dev/null 2>&1; then
  fail "refresh without a name fails under target root"
fi
assert_eq "$(tree_digest "$STAGED")" "$staged_before" "staged shipped defaults stay read-only"
pass "refresh uses staged defaults outside the root and writes only inside it with safe backups"

# --- confinement: escaping user symlinks are refused and never written --------
cat >"$TMP/bin/opener" <<'EOL'
#!/bin/bash
printf '%s\n' "$1" >>"$OPENER_LOG"
EOL
chmod +x "$TMP/bin/opener"
: >"$TMP/opener.log"
run_root_edit() {
  env -i PATH="$PATH" HOME="$HOME_DIR" XDG_CONFIG_HOME="$HOME_DIR/.config" \
    XDG_STATE_HOME="$HOME_DIR/.local/state" TOM_TARGET_ROOT="$TARGET" \
    TOM_CONFIG_DEFAULTS_DIR="$STAGED" TOM_CONFIG_OPENER="$TMP/bin/opener" \
    OPENER_LOG="$TMP/opener.log" LC_ALL=C PYTHONDONTWRITEBYTECODE=1 \
    "$PROJECT_ROOT/bin/tom" settings edit "$@"
}
# edit follows an absolute dotfiles symlink inside the target root.
run_root_edit input.conf || fail "edit of an absolute symlink inside target root"
assert_eq "$(tail -n 1 "$TMP/opener.log")" "$TARGET$HOME_DIR/dotfiles/input.conf" \
  "edit opens the target-rooted absolute link target"
: >"$TMP/opener.log"

# Relative user symlink escaping the target root.
backups_before_escape=$(find "$TARGET" -name '*.bak.*' -print | LC_ALL=C sort)
rm -f "$USER_CONFIG/hypr/hyprland.lua"
ln -s ../../../../../outside/outside.txt "$USER_CONFIG/hypr/hyprland.lua"
rc=0
out=$(run_root diff hyprland.lua 2>"$TMP/err") || rc=$?
assert_eq "$rc" 2 "diff refuses an escaping user symlink with exit 2"
assert_contains "$(cat "$TMP/err")" "refusing path outside the target root" "escaping diff link is refused"
rc=0
out=$(run_root refresh --yes hyprland.lua 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "refresh refuses an escaping user symlink"
assert_contains "$(cat "$TMP/err")" "refusing path outside the target root" "escaping refresh link is refused"
rc=0
out=$(run_root refresh --dry-run --yes hyprland.lua 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "refresh dry-run refuses an escaping user symlink"
assert_contains "$(cat "$TMP/err")" "refusing path outside the target root" "escaping dry-run link is refused"
rc=0
out=$(run_root path hyprland.lua 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "path refuses an escaping user symlink"
assert_contains "$(cat "$TMP/err")" "refusing path outside the target root" "escaping path link is refused"
rc=0
out=$(run_root_edit hyprland.lua 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "edit refuses an escaping user symlink"
assert_contains "$(cat "$TMP/err")" "refusing path outside the target root" "escaping edit link is refused"
assert_eq "$(cat "$TMP/opener.log")" "" "escaping edit never invokes the opener"
assert_eq "$(cat "$TMP/outside/outside.txt")" "outside secret" "refused escape left the outside file untouched"
assert_eq "$(tree_digest "$TMP/outside")" "$outside_before" "refused escape wrote nothing outside the target root"
assert_eq "$(find "$TARGET" -name '*.bak.*' -print | LC_ALL=C sort)" "$backups_before_escape" \
  "escaping user link probes created no backups"
rm -f "$USER_CONFIG/hypr/hyprland.lua"

# Parent-directory symlink escaping the target root.
TARGET2="$TMP/target2"
mkdir -p "$TARGET2$HOME_DIR/.config" "$TARGET2$HOME_DIR/.local/state"
ln -s "$TMP/outside-dir" "$TARGET2$HOME_DIR/.config/tom"
outside_dir_before2=$(tree_digest "$TMP/outside-dir")
rc=0
out=$(run_target "$TARGET2" path keyboard.conf 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "path refuses a config directory symlink escaping the root"
assert_contains "$(cat "$TMP/err")" "refusing path outside the target root" "escaping directory path is refused"
rc=0
out=$(run_target "$TARGET2" diff keyboard.conf 2>"$TMP/err") || rc=$?
assert_eq "$rc" 2 "diff refuses a config directory symlink escaping the root"
assert_contains "$(cat "$TMP/err")" "refusing path outside the target root" "escaping directory diff is refused"
rc=0
out=$(run_target "$TARGET2" refresh --yes keyboard.conf 2>"$TMP/err") || rc=$?
assert_eq "$rc" 1 "refresh refuses a config directory symlink escaping the root"
assert_contains "$(cat "$TMP/err")" "refusing path outside the target root" "escaping directory refresh is refused"
assert_eq "$(tree_digest "$TMP/outside-dir")" "$outside_dir_before2" "refused directory escape left outside files untouched"
assert_eq "$(cat "$TMP/outside-dir/keyboard.conf")" "outside config" "outside config content stayed unchanged"
assert_eq "$(tree_digest "$STAGED")" "$staged_before" "staged defaults remain unchanged after escape probes"
pass "escaping user symlinks and parent directory links are refused without writes outside the root"

pass "s0-settings-target-root"
