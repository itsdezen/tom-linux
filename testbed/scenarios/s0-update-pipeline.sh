#!/bin/bash
# S0 (update pipeline) — guarded updates, channels, snapshots, migrations,
# restart prompts and rollback with PATH stubs; never runs real pacman/snapper.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/bin" "$TMP/migrations"

for file in bin/tom-update-*; do bash -n "$file"; done
bash -n lib/tom/update.sh
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck --severity=warning -x bin/tom-update-* lib/tom/update.sh
fi

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }
jq_dir=$(dirname "$(command -v jq)")
py_dir=$(dirname "$(command -v python3)")
run_tom() {
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
    HOME="$TMP/home" PATH="$TMP/bin:$jq_dir:$py_dir:/usr/bin:/bin" \
    TOM_LANG="${TOM_TEST_LANG:-en}" \
    TOM_UPDATE_PACMAN="$TMP/bin/pacman" \
    TOM_UPDATE_PACMAN_LOCK="$TMP/pacman.lock" \
    TOM_UPDATE_BOOT_STATE="$TMP/boot-chain.json" \
    TOM_UPDATE_MIGRATIONS_DIR="$TMP/migrations" \
    TOM_UPDATE_SNAPSHOT_BACKEND="${TOM_TEST_SNAPSHOT_BACKEND:-snapper}" \
    TOM_UPDATE_SNAPPER_BIN="$TMP/bin/snapper" \
    TOM_UPDATE_BTRFS_SOURCE="${TOM_TEST_BTRFS_SOURCE:-/}" \
    TOM_UPDATE_BTRFS_DEST="${TOM_TEST_BTRFS_DEST:-}" \
    bin/tom "$@"
}
status() { run_tom update status --json | jq -c "$1"; }
reset_calls() { : >"$TMP/calls"; }
calls() { cat "$TMP/calls"; }

program checkupdates <<EOF2
#!/bin/bash
echo "checkupdates \$*" >>"$TMP/calls"
cat "$TMP/found"
[[ ! -s $TMP/complaint ]] || cat "$TMP/complaint" >&2
exit "\$(cat "$TMP/code")"
EOF2
program pacman <<EOF2
#!/bin/bash
echo "pacman \$* channel=\${TOM_UPDATE_CHANNEL:-}" >>"$TMP/calls"
if [[ \${1:-} == -Q ]]; then cat "$TMP/installed"; exit 0; fi
if [[ \${1:-} == -Qoq ]]; then exit 1; fi
if [[ \${1:-} == -Syu ]]; then
  [[ ! -s $TMP/pacman.out ]] || cat "$TMP/pacman.out" >&2
  exit "\$(cat "$TMP/pacman.code")"
fi
exit 1
EOF2
program nmcli <<EOF2
#!/bin/bash
cat "$TMP/network"
EOF2
program snapper <<EOF2
#!/bin/bash
echo "snapper \$*" >>"$TMP/calls"
case "\$*" in
  *" list --columns "*)
    cat "$TMP/snapper.list"; exit "\$(cat "$TMP/snapper.list.code")" ;;
  *" create "*)
    code=\$(cat "$TMP/snapper.create.code")
    if ((code != 0)); then [[ ! -s $TMP/snapper.create.err ]] || cat "$TMP/snapper.create.err" >&2; exit "\$code"; fi
    cat "$TMP/snapper.create.number"; exit 0 ;;
  *" status "*)
    cat "$TMP/snapper.status"; exit 0 ;;
  *" rollback "*)
    code=\$(cat "$TMP/snapper.rollback.code")
    if ((code != 0)); then [[ ! -s $TMP/snapper.rollback.err ]] || cat "$TMP/snapper.rollback.err" >&2; exit "\$code"; fi
    exit 0 ;;
  *) exit 1 ;;
esac
EOF2
program btrfs <<EOF2
#!/bin/bash
echo "btrfs \$*" >>"$TMP/calls"
exit "\$(cat "$TMP/btrfs.code")"
EOF2

answers() { printf '%b' "$1" >"$TMP/found"; echo "$2" >"$TMP/code"; printf '%b' "${3:-}" >"$TMP/complaint"; }
reset_fixture() {
  answers '' 2
  echo full >"$TMP/network"
  printf 'foo 1-1\nlinux 7.4-1\nold 1-1\n' >"$TMP/installed"
  echo 0 >"$TMP/pacman.code"; : >"$TMP/pacman.out"
  echo 0 >"$TMP/snapper.list.code"
  cat >"$TMP/snapper.list" <<'JSON'
{"root": [
  {"number": 0, "date": "", "description": "current", "pre-number": null, "type": "single"},
  {"number": 42, "date": "2026-12-28 01:02:03", "description": "Tom: before update", "pre-number": null, "type": "single"}
]}
JSON
  echo 0 >"$TMP/snapper.create.code"; : >"$TMP/snapper.create.err"; echo 42 >"$TMP/snapper.create.number"
  echo 0 >"$TMP/snapper.rollback.code"; : >"$TMP/snapper.rollback.err"
  printf '%s\n' '+..... /added' '-..... /removed' 'c..... /changed' '.p.... /mode' >"$TMP/snapper.status"
  echo 0 >"$TMP/btrfs.code"
  : >"$TMP/calls"
}
reset_fixture
RUN_RECORD=$TMP/home/.local/state/tom/update-run.json
ROLLBACK_RECORD=$TMP/home/.local/state/tom/update-rollback.json
MIGRATION_RECORD=$TMP/home/.local/state/tom/migrations.json
UPDATES_CONF=$TMP/home/.config/tom/updates.conf

# --- channel selection --------------------------------------------------------
assert_eq "$(run_tom update channel --json | jq -r .channel)" "stable" "default channel"
out=$(run_tom update channel edge)
assert_contains "$out" "Update channel set to edge." "channel set"
assert_eq "$(cat "$UPDATES_CONF")" "channel = edge" "plain-file channel state"
assert_eq "$(status .channel)" '"edge"' "status reads the channel"
assert_eq "$(run_tom update channel --json | jq -c .choices)" '["stable","edge","dev"]' "channel choices"
if out=$(run_tom update channel nightly 2>&1); then fail "unknown channel must fail"; fi
assert_contains "$out" "unknown update channel: nightly" "unknown channel error"
assert_eq "$(status .channel)" '"edge"' "invalid channel changes nothing"
run_tom settings set updates.channel dev >/dev/null
assert_eq "$(status .channel)" '"dev"' "settings command writes the same state"
run_tom update channel stable >/dev/null
TOM_TEST_LANG="vi"; out=$(run_tom update channel edge); TOM_TEST_LANG="en"
assert_contains "$out" "Đã đặt kênh cập nhật thành edge." "Vietnamese channel message"
run_tom update channel stable >/dev/null
pass "channel selection keeps plain-file state and validates choices"

# --- check + dry run ----------------------------------------------------------
answers 'foo 1-1 -> 2-1\nlinux 7.4-1 -> 7.5-1\nold 1-1 -> 0.9-2 [ignored]\n' 0
out=$(run_tom update check)
assert_contains "$out" "2 updates available" "check count"
assert_contains "$out" "old 1-1 -> 0.9-2 (held back)" "held package listed"
reset_calls
out=$(run_tom update apply --dry-run)
assert_contains "$out" "1. Take a snapshot to return to" "dry-run snapshot plan"
assert_contains "$out" "2. Install 2 updates" "dry-run install plan"
assert_contains "$out" "3. Restart the computer, for linux" "dry-run restart plan"
assert_contains "$out" "foo 1-1 -> 2-1" "dry-run package list"
calls_text=$(calls)
assert_not_contains "$calls_text" "snapper -c root create" "dry-run does not snapshot"
assert_not_contains "$calls_text" "pacman -Syu" "dry-run does not install"
[[ ! -e $RUN_RECORD ]] || fail "dry-run must not write update state"
assert_eq "$(run_tom update apply --dry-run --json | jq -c '[.dry_run, .count, (.plan | length)]')" \
  '[true,2,3]' "dry-run JSON"
pass "dry-run previews the pipeline and touches nothing"

# --- failure paths ------------------------------------------------------------
# Missing pacman.
mv "$TMP/bin/pacman" "$TMP/pacman.stub"
reset_calls
if out=$(run_tom update apply 2>&1); then fail "missing pacman must fail"; fi
assert_contains "$out" "needs pacman" "missing pacman error"
assert_not_contains "$(calls)" "snapper -c root create" "no snapshot without pacman"
assert_not_contains "$(calls)" "pacman -Syu" "no package call without pacman"
mv "$TMP/pacman.stub" "$TMP/bin/pacman"

# Pacman lock held.
touch "$TMP/pacman.lock"
reset_calls
if out=$(run_tom update apply 2>&1); then fail "pacman lock must fail"; fi
assert_contains "$out" "lock file exists: $TMP/pacman.lock" "lock error names lock"
assert_not_contains "$(calls)" "snapper -c root create" "no snapshot while locked"
rm -f "$TMP/pacman.lock"

# Offline and captive portal.
for network in none limited; do
  echo "$network" >"$TMP/network"
  reset_calls
  if out=$(run_tom update apply 2>&1); then fail "offline ($network) must fail"; fi
  assert_contains "$out" "offline" "offline error ($network)"
  assert_not_contains "$(calls)" "snapper -c root create" "no snapshot offline ($network)"
done
echo portal >"$TMP/network"
if out=$(run_tom update apply 2>&1); then fail "portal must fail"; fi
assert_contains "$out" "sign in" "portal error"
echo full >"$TMP/network"

# No snapper.
mv "$TMP/bin/snapper" "$TMP/snapper.stub"
reset_calls
if out=$(run_tom update apply 2>&1); then fail "missing snapper must fail"; fi
assert_contains "$out" "needs snapper" "missing snapper error"
assert_not_contains "$(calls)" "pacman -Syu" "no install without snapshot"
mv "$TMP/snapper.stub" "$TMP/bin/snapper"

# Snapshot command failure.
echo 1 >"$TMP/snapper.create.code"; echo "snapshot backend broke" >"$TMP/snapper.create.err"
reset_calls
if out=$(run_tom update apply 2>&1); then fail "snapshot failure must fail"; fi
assert_contains "$out" "Taking a snapshot failed: snapshot backend broke" "snapshot failure error"
assert_not_contains "$(calls)" "pacman -Syu" "no install after snapshot failure"
echo 0 >"$TMP/snapper.create.code"; : >"$TMP/snapper.create.err"

# Pacman failure after snapshot; migration must not run.
cat >"$TMP/migrations/001-ok.sh" <<'SH'
#!/bin/bash
printf '%s\n' "$TOM_UPDATE_MIGRATION" >>"$TOM_MIGRATION_LOG"
SH
chmod +x "$TMP/migrations/001-ok.sh"
export TOM_MIGRATION_LOG=$TMP/migration.log
: >"$TOM_MIGRATION_LOG"
echo 1 >"$TMP/pacman.code"; echo "error: failed to commit transaction" >"$TMP/pacman.out"
reset_calls
if out=$(run_tom update apply 2>&1); then fail "pacman failure must fail"; fi
assert_contains "$out" "Update failed: error: failed to commit transaction" "pacman failure error"
assert_contains "$out" "tom update rollback 42" "rollback hint after failure"
assert_eq "$(jq -c '[.status, .step, .snapshot]' "$RUN_RECORD")" '["failed","pacman",42]' "failed pacman state"
[[ ! -s $TOM_MIGRATION_LOG ]] || fail "migrations must not run after pacman failure"
[[ ! -e $MIGRATION_RECORD ]] || fail "failed pacman must not write migration markers"
calls_text=$(calls)
create_line=$(grep -n "snapper -c root create -d Tom: before update --print-number --cleanup-algorithm number --userdata important=yes" <<<"$calls_text" | cut -d: -f1)
install_line=$(grep -n "pacman -Syu --noconfirm --ignore old channel=stable" <<<"$calls_text" | cut -d: -f1)
[[ -n $create_line && -n $install_line && $create_line -lt $install_line ]] ||
  fail "snapshot must happen before pacman: $calls_text"
echo 0 >"$TMP/pacman.code"; : >"$TMP/pacman.out"

# pacman succeeds although no initramfs could be built for the new kernel.
echo '{"pending": true}' >"$TMP/boot-chain.json"
reset_calls
if out=$(run_tom update apply 2>&1); then fail "a kernel that is not ready must fail"; fi
assert_contains "$out" "the new kernel is not ready to start" "unfinished kernel error"
assert_contains "$out" "tom update rollback 42" "rollback hint for an unfinished kernel"
assert_eq "$(jq -c '[.status, .step, .snapshot]' "$RUN_RECORD")" '["failed","boot",42]' "unfinished kernel state"
rm "$TMP/boot-chain.json"

# Migration failure: earlier migration is recorded once, failed one is not.
cat >"$TMP/migrations/002-fail.sh" <<'SH'
#!/bin/bash
printf '%s\n' "$TOM_UPDATE_MIGRATION" >>"$TOM_MIGRATION_LOG"
echo "migration boom" >&2
exit 7
SH
chmod +x "$TMP/migrations/002-fail.sh"
reset_calls
if out=$(run_tom update apply 2>&1); then fail "migration failure must fail"; fi
assert_contains "$out" "Migration 002-fail.sh failed: migration boom" "migration failure error"
assert_eq "$(jq -c '[.status, .step, .snapshot]' "$RUN_RECORD")" '["failed","migrations",42]' "failed migration state"
assert_eq "$(jq -r '.applied | keys | join(",")' "$MIGRATION_RECORD")" "001-ok.sh" "only successful migration recorded"
assert_eq "$(cat "$TOM_MIGRATION_LOG")" "001-ok.sh
002-fail.sh" "migrations ran in sorted order"
pass "guards, snapshot and failure paths stop cleanly without real tools"

# --- successful apply + migrations once per user ------------------------------
rm -f "$TMP/migrations/002-fail.sh"
cat >"$TMP/migrations/003-good.sh" <<'SH'
#!/bin/bash
printf '%s\n' "$TOM_UPDATE_MIGRATION" >>"$TOM_MIGRATION_LOG"
printf '%s\n' "$TOM_UPDATE_MIGRATION|$TOM_UPDATE_CHANNEL|$TOM_UPDATE_FROM" >"$TOM_MIGRATION_ENV"
SH
chmod +x "$TMP/migrations/003-good.sh"
export TOM_MIGRATION_ENV=$TMP/migration.env
: >"$TOM_MIGRATION_LOG"
echo 43 >"$TMP/snapper.create.number"
reset_calls
out=$(run_tom update apply)
assert_contains "$out" "Held back, not installed: old" "held packages skipped"
assert_contains "$out" "Snapshot 43 taken." "snapshot taken"
assert_contains "$out" "Installing updates from the stable channel..." "install progress"
assert_contains "$out" "Installed 2 updates from the stable channel." "installed count"
assert_contains "$out" "tom update rollback 43" "rollback hint"
assert_contains "$out" "Ran migrations: 003-good.sh" "migration message"
assert_contains "$out" "Restart the computer, for linux" "restart prompt"
assert_eq "$(cat "$TOM_MIGRATION_LOG")" "003-good.sh" "already-applied migration was not rerun"
[[ $(cat "$TOM_MIGRATION_ENV") == "003-good.sh|stable|"* ]] || fail "migration env: $(cat "$TOM_MIGRATION_ENV")"
assert_eq "$(jq -r '.applied | keys | join(",")' "$MIGRATION_RECORD")" "001-ok.sh,003-good.sh" "migration markers"
assert_eq "$(jq -c '[.status, .step, .snapshot, .channel, .packages, .migrations, .restart.kind, .restart.packages]' "$RUN_RECORD")" \
  '["ok","done",43,"stable",2,["003-good.sh"],"computer",["linux"]]' "successful run state"
assert_eq "$(status '[.last_update.status, .last_update.snapshot, .last_update.channel]')" '["ok",43,"stable"]' "status shows last update"
assert_contains "$(run_tom update status)" "last update:" "human status shows last update"

# Applying again does not rerun migrations.
echo 44 >"$TMP/snapper.create.number"
: >"$TOM_MIGRATION_LOG"
out=$(run_tom update apply)
assert_contains "$out" "No migrations needed." "second apply needs no migrations"
[[ ! -s $TOM_MIGRATION_LOG ]] || fail "migrations must run once per user"
assert_eq "$(jq -c .migrations "$RUN_RECORD")" '[]' "second run records no migrations"

# JSON mode keeps stdout machine-readable and progress on stderr.
echo 45 >"$TMP/snapper.create.number"
out=$(run_tom update apply --json 2>"$TMP/apply.err")
assert_eq "$(jq -c '[.ok, .snapshot, .packages, .restart.kind]' <<<"$out")" '[true,45,2,"computer"]' "JSON apply result"
assert_contains "$(cat "$TMP/apply.err")" "Installing updates" "progress goes to stderr in JSON mode"

# Session restart prompt.
answers 'hyprland 1-1 -> 2-1\n' 0
printf 'foo 2-1\nlinux 7.5-1\nold 1-1\nhyprland 1-1\n' >"$TMP/installed"
run_tom update check >/dev/null
echo 46 >"$TMP/snapper.create.number"
out=$(run_tom update apply)
assert_contains "$out" "Installed 1 update from the stable channel." "single update wording"
assert_contains "$out" "Log out and in again, for hyprland" "session restart prompt"
assert_eq "$(jq -r '.restart.kind' "$RUN_RECORD")" "session" "session restart state"

# Nothing to do after a check with no updates.
answers '' 2
run_tom update check >/dev/null
reset_calls
out=$(run_tom update apply)
assert_eq "$out" "Nothing to do" "nothing to do"
assert_not_contains "$(calls)" "snapper -c root create" "nothing to do takes no snapshot"
assert_not_contains "$(calls)" "pacman -Syu" "nothing to do runs no package command"
# Without any answer so far, that must not be claimed.
rm "$TMP/home/.local/state/tom/updates.json"
answers '' 1 'ERROR: Cannot find the fakeroot binary.\\n'
reset_calls
if out=$(run_tom update apply 2>&1); then fail "a check that failed must fail the update"; fi
assert_contains "$out" "Checking also needs the package fakeroot." "why nothing could be checked"
assert_eq "$(jq -r '"\(.status) \(.step)"' "$RUN_RECORD")" "failed check" "the failed check is recorded"
assert_not_contains "$(calls)" "pacman -Syu" "a failed check installs nothing"
grep -q '^fakeroot ' install/tom-base.packages || fail "checkupdates needs fakeroot"
pass "apply snapshots, installs, runs migrations once and prompts restart"

# --- btrfs snapshot seam and backend validation -------------------------------
answers 'foo 1-1 -> 2-1\n' 0
printf 'foo 1-1\n' >"$TMP/installed"
run_tom update check >/dev/null
: >"$TOM_MIGRATION_LOG"
rm -rf "$TMP/migrations"
echo 47 >"$TMP/snapper.create.number"
reset_calls
out=$(TOM_TEST_SNAPSHOT_BACKEND=btrfs TOM_TEST_BTRFS_SOURCE=/ TOM_TEST_BTRFS_DEST="$TMP/btrfs-snap" run_tom update apply)
assert_contains "$out" "Snapshot btrfs:$TMP/btrfs-snap taken." "btrfs snapshot seam"
assert_contains "$(calls)" "btrfs subvolume snapshot -r / $TMP/btrfs-snap" "btrfs command"
assert_eq "$(jq -r .snapshot "$RUN_RECORD")" "btrfs:$TMP/btrfs-snap" "btrfs snapshot state"
if out=$(TOM_TEST_SNAPSHOT_BACKEND=zfs run_tom update apply 2>&1); then
  fail "unknown snapshot backend must fail"
fi
assert_contains "$out" "Unknown snapshot backend: zfs" "unknown backend error"
mkdir -p "$TMP/migrations"
pass "btrfs snapshot backend seam and backend validation"

# --- rollback -----------------------------------------------------------------
reset_fixture
answers 'foo 1-1 -> 2-1\n' 0
printf 'foo 1-1\n' >"$TMP/installed"
run_tom update check >/dev/null

out=$(run_tom update rollback --dry-run 42)
assert_contains "$out" "Snapshot 42, 2026-12-28 01:02:03 Tom: before update" "rollback preview header"
assert_contains "$out" "Going back would remove 1, bring back 1 and restore 2 files." "rollback preview"
assert_eq "$(run_tom update rollback --dry-run --json 42 | jq -c .files)" \
  '{"added":1,"removed":1,"changed":2}' "rollback preview JSON"

reset_calls
if out=$(run_tom update rollback 42 2>&1); then fail "rollback needs confirmation"; fi
assert_contains "$out" "--yes" "confirmation message names flag"
assert_not_contains "$(calls)" "snapper -c root rollback" "unconfirmed rollback makes no change"

if out=$(run_tom update rollback --yes 99 2>&1); then fail "unknown snapshot must fail"; fi
assert_contains "$out" "there is no snapshot 99" "unknown snapshot error"
assert_not_contains "$(calls)" "snapper -c root rollback" "unknown snapshot makes no change"

mv "$TMP/bin/snapper" "$TMP/snapper.stub"
if out=$(run_tom update rollback --yes 42 2>&1); then fail "rollback without snapper must fail"; fi
assert_contains "$out" "not installed" "missing snapper rollback error"
mv "$TMP/snapper.stub" "$TMP/bin/snapper"

echo 1 >"$TMP/snapper.rollback.code"; echo "cannot rollback busy" >"$TMP/snapper.rollback.err"
reset_calls
if out=$(run_tom update rollback --yes 42 2>&1); then fail "failed rollback must fail"; fi
assert_contains "$out" "Rolling back to snapshot 42 failed: cannot rollback busy" "rollback failure error"
assert_eq "$(jq -c '[.status, .snapshot]' "$ROLLBACK_RECORD")" '["failed",42]' "failed rollback state"
echo 0 >"$TMP/snapper.rollback.code"; : >"$TMP/snapper.rollback.err"

reset_calls
out=$(run_tom update rollback --yes 42)
assert_contains "$out" "Rolling back to snapshot 42. Restart the computer to finish." "rollback success message"
assert_contains "$(calls)" "snapper -c root rollback 42" "rollback calls snapper"
assert_eq "$(jq -c '[.status, .snapshot, .error]' "$ROLLBACK_RECORD")" '["ok",42,null]' "rollback state"
assert_eq "$(status '[.last_rollback.status, .last_rollback.snapshot]')" '["ok",42]' "status shows last rollback"
assert_contains "$(run_tom update status)" "last rollback:" "human status shows rollback"
assert_eq "$(run_tom update rollback --yes --json 42 | jq -c '[.ok, .snapshot, .reboot_required]')" \
  '[true,42,true]' "rollback JSON"
pass "rollback previews, confirms, records and restores via snapper seam"

# --- Vietnamese CLI messages --------------------------------------------------
answers '' 1 '==> ERROR: Cannot fetch updates\n'
echo none >"$TMP/network"
code=0
TOM_TEST_LANG="vi"; out=$(run_tom update check 2>&1) || code=$?; TOM_TEST_LANG="en"
assert_eq "$code" 2 "Vietnamese offline exit status"
assert_contains "$out" "Máy tính này đang ngoại tuyến." "Vietnamese offline message"
answers 'foo 1-1 -> 2-1\n' 0
printf 'foo 1-1\n' >"$TMP/installed"
TOM_TEST_LANG="vi"; out=$(run_tom update check); TOM_TEST_LANG="en"
assert_contains "$out" "Có 1 bản cập nhật" "Vietnamese check result"
assert_contains "$out" "foo 1-1 -> 2-1" "Vietnamese package line"
pass "update CLI messages translate to Vietnamese with English fallback"

# --- crypttab.initramfs migration through the real migration runner -----------
# TOM_UPDATE_ROOT is Tom's install prefix, not the target root: the runner must
# pass the separate migration root and retry a failed rebuild.
mig_root="$TMP/migrate-through-runner"
mkdir -p "$mig_root/etc" "$TMP/mig-runner-migrations" "$TMP/mig-runner-bin"
cp "$PROJECT_ROOT/packages/tom-boot/migrations/2027010101-crypttab-initramfs.sh" \
  "$TMP/mig-runner-migrations/2027010101-crypttab-initramfs.sh"
printf '# Generated by tom-boot-chain.\ncryptroot UUID=88888888-8888-4888-8888-888888888888 none luks,discard\ndata UUID=99999999-9999-4999-8999-999999999999 /key luks\n' >"$mig_root/etc/crypttab"
cat >"$TMP/mig-runner-bin/tom-boot-rebuild" <<'SH'
#!/bin/sh
if [ -e "$TOM_MIG_FAIL" ]; then exit 1; fi
echo rebuilt >>"$TOM_MIG_REBUILT"
SH
chmod +x "$TMP/mig-runner-bin/tom-boot-rebuild"
run_migration_runner() {
  (
    export PATH="$TMP/mig-runner-bin:$jq_dir:$py_dir:/usr/bin:/bin" HOME="$TMP/mig-home" \
      TOM_STATE_HOME="$TMP/mig-state" TOM_UPDATE_ROOT="$PROJECT_ROOT" \
      TOM_MIGRATION_ROOT="$mig_root" TOM_MIG_REBUILT="$TMP/mig-runner-rebuilt" \
      TOM_UPDATE_MIGRATIONS_DIR="$TMP/mig-runner-migrations" \
      TOM_UPDATE_MIGRATIONS_RECORD="$TMP/mig-state/tom/migrations.json" \
      TOM_MIG_FAIL="${TOM_MIG_FAIL:-}"
    source "$PROJECT_ROOT/lib/tom/update.sh"
    tom_update_migrations_run "" stable
  )
}
touch "$TMP/mig-fail"
if TOM_MIG_FAIL="$TMP/mig-fail" run_migration_runner >/dev/null 2>&1; then
  fail "runner migration must fail when rebuild fails"
fi
assert_contains "$(cat "$mig_root/etc/crypttab.initramfs")" "cryptroot UUID=88888888-8888-4888-8888-888888888888 none luks,discard" "runner migration moved root mapping"
assert_contains "$(cat "$mig_root/etc/crypttab")" "data UUID=99999999-9999-4999-8999-999999999999 /key luks" "runner migration kept other entries"
assert_file "$mig_root/var/lib/tom/crypttab-initramfs-rebuild-pending"
run_migration_runner >/dev/null 2>&1 || fail "runner migration retry should succeed after rebuild"
[[ ! -e $mig_root/var/lib/tom/crypttab-initramfs-rebuild-pending ]] || fail "pending rebuild marker cleared"
[[ $(wc -l <"$TMP/mig-runner-rebuilt") == 1 ]] || fail "rebuild runs only once on success"
assert_contains "$(cat "$TMP/mig-state/tom/migrations.json")" "2027010101-crypttab-initramfs.sh" "migration recorded after success"
pass "update migration runner uses the target root and retries failed rebuilds"

printf '\nS0 update pipeline checks passed.\n'
