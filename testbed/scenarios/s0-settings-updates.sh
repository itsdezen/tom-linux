#!/bin/bash
# S0 (updates) — `tom update`: checking, being offline, what was installed
# since, snapshots and the previews; and the words of the Updates page. The
# stand-ins answer as pacman-contrib 1.x and snapper 0.13 do on Arch.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/bin"

for file in bin/tom-update-*; do bash -n "$file"; done
bash -n lib/tom/update.sh
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning -x bin/tom-update-* lib/tom/update.sh
fi

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }
# Only these programs and the system's basic ones, whatever is installed here.
jq_dir=$(dirname "$(command -v jq)")
run_tom() {
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT HOME="$TMP/home" PATH="$TMP/bin:$jq_dir:/usr/bin:/bin" bin/tom "$@"
}
status() { run_tom update status --json | jq -c "$1"; }
RECORD=$TMP/home/.local/state/tom/updates.json

program checkupdates <<EOF2
#!/bin/bash
echo "checkupdates \$*" >>"$TMP/calls"
cat "$TMP/found"
[[ ! -s $TMP/complaint ]] || cat "$TMP/complaint" >&2
exit "\$(cat "$TMP/code")"
EOF2
program pacman <<EOF2
#!/bin/bash
echo "pacman \$*" >>"$TMP/calls"
[[ \$* == -Q ]] || exit 1
cat "$TMP/installed"
EOF2
program nmcli <<<"#!/bin/bash
cat '$TMP/network'"
program snapper <<EOF2
#!/bin/bash
echo "snapper \$*" >>"$TMP/calls"
cat "$TMP/snapper"
exit "\$(cat "$TMP/snapper.code")"
EOF2
answers() { printf '%b' "$1" >"$TMP/found"; echo "$2" >"$TMP/code"; printf '%b' "${3:-}" >"$TMP/complaint"; }
: >"$TMP/calls"
echo full >"$TMP/network"
printf 'foo 1-1\nlinux 7.4-1\nold 1-1\n' >"$TMP/installed"
echo "Unknown config." >"$TMP/snapper"
echo 1 >"$TMP/snapper.code"

# --- before the first check --------------------------------------------------
assert_eq "$(status '[.count, .checked_at, .plan, .can_install, .can_restore, .channel, .channel_used]')" \
  '[0,null,[],true,true,"stable",false]' "never checked"
assert_contains "$(run_tom update status)" "not checked yet" "status in words"
[[ ! -e $RECORD ]] || fail "asking for the status writes nothing"
mkdir -p "${RECORD%/*}"
for damage in '{oops' '[]' '{"count": 3}' '{"packages": "x"}' ''; do
  printf '%s' "$damage" >"$RECORD"
  assert_eq "$(status '[.count, .checked_at]')" '[0,null]' "a damaged record: $damage"
done
rm "$RECORD"
pass "nothing is claimed without a check"

# --- checking ----------------------------------------------------------------
answers 'foo 1-1 -> 2-1\nlinux 7.4-1 -> 7.5-1\nold 1-1 -> 1:0.9-2 [ignored]\n' 0
out=$(run_tom update check)
assert_contains "$out" "2 updates available" "the number leaves out what is held back"
assert_contains "$out" "old 1-1 -> 1:0.9-2 (held back)" "which is listed"
assert_eq "$(jq -c '[.count, .problem, .packages[0]]' "$RECORD")" '[2,null,{"name":"foo","from":"1-1","to":"2-1","held":false}]' "the record"
assert_eq "$(jq -r '.checked_at | test("^[0-9-]{10}T[0-9:]{8}Z$")' "$RECORD")" true "with the time"
out=$(run_tom update apply --dry-run)
assert_contains "$out" "1. A snapshot is needed before updating." "no snapshot is promised"
assert_contains "$out" "3. Restart the computer, for linux" "a new kernel needs a restart"
before=$(cat "$RECORD")
if out=$(run_tom update apply 2>&1); then fail "a snapshot is required before installing"; fi
assert_contains "$out" "Taking a snapshot failed" "and says so"
if out=$(run_tom update rollback --yes 1 2>&1); then fail "restoring needs a snapshot"; fi
assert_contains "$out" "not set up" "and names the reason"
if run_tom update rollback 1 2>/dev/null; then fail "restoring asks for confirmation"; fi
pass "a check and its preview"

# --- no answer ---------------------------------------------------------------
answers '' 1 '==> ERROR: Cannot fetch updates\n'
echo none >"$TMP/network"
code=0
out=$(run_tom update check 2>&1) || code=$?
assert_eq "$code" 2 "offline has a status of its own"
assert_contains "$out" "offline" "and a reason"
assert_eq "$(jq -c .packages "$RECORD")" "$(jq -c .packages <<<"$before")" "what was known is kept"
assert_eq "$(jq -r .checked_at "$RECORD")" "$(jq -r .checked_at <<<"$before")" "with its time"
assert_eq "$(status '[.count, .problem.kind]')" '[2,"offline"]' "both are shown"
echo portal >"$TMP/network"
assert_contains "$(run_tom update check 2>&1 || true)" "sign in" "a network with a login page"
echo full >"$TMP/network"
code=0
out=$(run_tom update check 2>&1) || code=$?
assert_eq "$code $out" "1 tom: Cannot fetch updates" "online, the program's own reason"
answers '' 1 '==> ERROR: Cannot find the fakeroot binary.\n'
assert_contains "$(run_tom update check 2>&1 || true)" "package fakeroot" "a missing part is named"
mv "$TMP/bin/checkupdates" "$TMP/checkupdates"
if ! PATH=/usr/bin:/bin command -v checkupdates >/dev/null; then
  assert_contains "$(run_tom update check 2>&1 || true)" "pacman-contrib" "a missing program is named"
  assert_eq "$(status .can_check)" false "and known"
fi
mv "$TMP/checkupdates" "$TMP/bin/checkupdates"
pass "failed checks"

# --- installed since ---------------------------------------------------------
printf 'foo 2-1\nold 1-1\n' >"$TMP/installed"
assert_eq "$(status '[.count, [.packages[].name]]')" '[0,["old"]]' "installed and removed packages are not offered"
assert_eq "$(jq .count "$RECORD")" 0 "nor counted in the Action Center"
answers '' 2
assert_eq "$(run_tom update check)" "Up to date" "no updates"
assert_eq "$(status .problem)" null "an answer clears the problem"
answers 'hyprland 1-1 -> 2-1\n' 0
echo 'hyprland 1-1' >"$TMP/installed"
run_tom update check >/dev/null
assert_eq "$(status '.plan[2]')" '"Log out and in again, for hyprland"' "the desktop needs a new login"
answers 'foo 1-1 -> 2-1\n' 0
echo 'foo 1-1' >"$TMP/installed"
run_tom update check >/dev/null
assert_eq "$(status '.plan[1:]')" '["Install 1 update","No restart"]' "other programs do not"
pass "installed since the check"

# --- snapshots ---------------------------------------------------------------
: >"$TMP/calls"
assert_contains "$(status .snapshots.reason)" "not set up" "without a configuration"
echo "No permissions." >"$TMP/snapper"
assert_contains "$(status .snapshots.reason)" "may not see them" "without permission"
assert_contains "$(status '.plan[0]')" "Take a snapshot" "an administrator could take one all the same"
cat >"$TMP/snapper" <<'EOF2'
{"root": [
  {"number": 0, "date": "", "description": "current", "pre-number": null, "type": "single"},
  {"number": 1, "date": "2026-12-27 18:58:02", "description": "before update", "pre-number": null, "type": "single"},
  {"number": 2, "date": "2026-12-28 18:58:02", "description": "two \"quoted\"", "pre-number": null, "type": "single"}
]}
EOF2
echo 0 >"$TMP/snapper.code"
assert_eq "$(status '[.snapshots.available, [.snapshots.list[].number], .snapshots.list[0].description]')" '[true,[2,1],"two \"quoted\""]' "newest first"
assert_contains "$(status '.plan[0]')" "Take a snapshot" "now one could be taken"
program snapper <<EOF2
#!/bin/bash
echo "snapper \$*" >>"$TMP/calls"
if [[ \$* == *" status 1..0" ]]; then
  printf '%s\n' "+..... /new file" "-..... /etc/gone" "c..... /etc/changed" ".p.... /etc/mode"
else
  cat "$TMP/snapper"
fi
EOF2
assert_contains "$(run_tom update rollback --dry-run 1)" "remove 1, bring back 1 and restore 2 files" "comparing"
assert_eq "$(run_tom update rollback --dry-run --json 1 | jq -c .files)" '{"added":1,"removed":1,"changed":2}' "as JSON"
for bad in 0 7 -1 1..2 'x;y'; do
  if run_tom update rollback --dry-run "$bad" >/dev/null 2>&1; then fail "snapshot $bad"; fi
done
if grep -vE '^(checkupdates |pacman -Q(oq .*)?|snapper (--jsonout )?-c root (list --columns .*|status 1\.\.0))$' "$TMP/calls"; then
  fail "only questions are asked"
fi
pass "snapshots"

# --- channel -----------------------------------------------------------------
run_tom settings set updates.channel edge >/dev/null
assert_eq "$(cat "$TMP/home/.config/tom/updates.conf")" "channel = edge" "a plain file"
assert_eq "$(status .channel)" '"edge"' "is what the status shows"
if run_tom settings set updates.channel nightly 2>/dev/null; then fail "an unknown channel"; fi
pass "channel"

if command -v node >/dev/null; then
  TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "words of the Updates page"
const assert = require("assert/strict")
const System = require(`${process.env.TOM_ROOT}/shell/models/SystemModel.js`)
const now = Date.parse("2026-12-28T12:00:00Z")
const ago = text => System.ago(text, now)
assert.deepEqual(["2026-12-28T11:59:40Z", "2026-12-28T11:59:00Z", "2026-12-28T09:30:00Z", "2026-12-26T12:00:00Z", "2026-12-29T00:00:00Z", null, "x"].map(ago),
  ["just now", "1 minute ago", "2 hours ago", "2 days ago", "at an unknown time", "", ""])
assert.equal(System.headline(null, false), "Reading\u2026")
assert.equal(System.headline({ checked_at: null, count: 0 }, false), "Not checked yet", "never \"up to date\" without a check")
assert.equal(System.headline({ checked_at: "x", count: 1 }, false), "1 update available")
assert.equal(System.problemText({ problem: { message: "Offline." }, checked_at: null }, now), "Offline.")
assert.equal(System.sourceText({ source: { kind: "checkout", branch: null, commit: "abc", changed: true } }), "A git checkout, no branch abc, with changes")
assert.equal(System.rollbackText({ files: { added: 0, removed: 0, changed: 0 } }), "Nothing has changed since.")
assert.equal(System.parse("{", "a"), null)
assert.equal(System.parse("null", "a"), null)
EOL
  pass "words of the Updates page"
else
  skip "words of the Updates page" "node not found"
fi

pass "s0-settings-updates"
