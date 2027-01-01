#!/bin/bash
# S0 (lock screen) — the lock's rules, `tom lock`, the shell's supervisor, and,
# where PySide6 is available, the whole lock against stubs with a stand-in for
# PAM. Real password checks and the compositor's part need a Linux session; see
# docs/architecture.md.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }

# --- files -------------------------------------------------------------------
bash -n bin/tom-lock
bash -n config/hypr/shell.sh
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning -x bin/tom-lock config/hypr/shell.sh
fi
[[ $(grep -c '^-\{0,1\}auth ' shell/pam/tom-lock) -ge 4 ]] || fail "the PAM file checks passwords"
if grep -vE '^#|^-?auth ' shell/pam/tom-lock; then fail "the PAM file only checks passwords"; fi
# The stand-in for PAM must stay in the tests, and IPC must not open the lock.
if grep -rn 'catnap' shell styles bin lib config --include='*' | grep -v '^shell/tests/'; then
  fail "test password outside the tests"
fi
if sed -n '/IpcHandler {/,$p' shell/shell.qml | grep -nE 'lock\.(release|finish|settle|submit|password)'; then
  fail "IPC can unlock"
fi
pass "lock files"

# --- tom lock reports what happened ------------------------------------------
quickshell_says() {
  program quickshell <<EOF2
#!/bin/bash
echo "\$*" >>"$TMP/calls"
[[ \$* == *"shell status" ]] && printf '%s\n' '{"lock":"$1"}'
exit ${2:-0}
EOF2
}
tom_lock() { PATH="$TMP/bin:$PATH" bin/tom lock 2>&1; }
quickshell_says locked
assert_eq "$(tom_lock)" "" "a confirmed lock is quiet"
assert_contains "$(cat "$TMP/calls")" "call shell lock" "the shell is asked"
quickshell_says unlocked
if out=$(tom_lock); then fail "a refused lock must fail"; fi
assert_contains "$out" "NOT locked" "a refused lock"
quickshell_says locked 1
if out=$(tom_lock); then fail "a shell that is not running must fail"; fi
assert_contains "$out" "NOT locked" "no shell"
pass "tom lock"

# --- the supervisor starts the shell again -----------------------------------
program quickshell <<EOF2
#!/bin/bash
echo run >>"$TMP/runs"
[[ \$(wc -l <"$TMP/runs") -lt 3 ]] && exit 139
exit 0
EOF2
program sleep <<<'#!/bin/bash'
program hyprctl <<<"#!/bin/bash
echo \"\$*\" >>'$TMP/notified'"
export XDG_DATA_HOME="$TMP/new-user"
PATH="$TMP/bin:$PATH" bash config/hypr/shell.sh 2>/dev/null
[[ -d $TMP/new-user/applications ]] || fail "a new user has the folder of apps the shell follows"
assert_eq "$(wc -l <"$TMP/runs" | tr -d ' ')" 3 "restarted until it ended normally"
program quickshell <<EOF2
#!/bin/bash
echo run >>"$TMP/crashes"
exit 1
EOF2
if PATH="$TMP/bin:$PATH" bash config/hypr/shell.sh 2>/dev/null; then fail "a shell that cannot start"; fi
assert_eq "$(wc -l <"$TMP/crashes" | tr -d ' ')" 5 "it gives up after five"
assert_contains "$(cat "$TMP/notified")" "keeps stopping" "and says so"
rm "$TMP/bin/sleep"
pass "shell supervisor"

# --- rules -------------------------------------------------------------------
if command -v node >/dev/null; then
  TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "lock rules"
const assert = require("assert/strict")
const Lock = require(`${process.env.TOM_ROOT}/shell/models/LockModel.js`)
const phases = state => state.phase
let state = Lock.initial()
assert.equal(Lock.isLocked(state), false)
state = Lock.lock(state)
assert.equal(phases(state), "locking")
assert.equal(Lock.lock(state), state, "locking twice changes nothing")
assert.equal(Lock.canSubmit(state, "x", 0), false, "not before the screens are covered")
state = Lock.secured(state)
assert.equal(Lock.canSubmit(state, "", 0), false)
assert.equal(Lock.canSubmit(state, "x", 0), true)

// Only a success while checking opens; every other outcome keeps the lock.
assert.equal(Lock.result(state, "success", "", 0), state, "an answer nobody asked for is ignored")
for (const outcome of ["failed", "error", "maxtries", "", undefined, "Success"]) {
  assert.equal(phases(Lock.result(Lock.checking(state), outcome, "", 0)), "locked", String(outcome))
}
assert.equal(phases(Lock.result(Lock.checking(state), "success", "", 0)), "unlocking")
assert.equal(phases(Lock.result(Lock.ended(state), "success", "", 0)), "unlocked")

// Waiting grows and never shrinks.
const delays = Array.from({ length: 12 }, (_, count) => Lock.delay(count))
assert.deepEqual(delays.slice(0, 6), [0, 0, 0, 5, 5, 15])
assert.deepEqual(delays, [...delays].sort((a, b) => a - b))
for (let count = 1; count <= 3; count++) state = Lock.result(Lock.checking(state), "failed", "", 1000)
assert.equal(state.failures, 3)
assert.equal(Lock.canSubmit(state, "x", 5999), false)
assert.equal(Lock.canSubmit(state, "x", 6000), true)
state = Lock.result(Lock.checking(state), "failed", "The account is locked due to 10 failed logins.\n(2 minutes left to unlock)\n", 0)
assert.equal(Lock.waiting(state, 0), 120)
assert.equal(Lock.hint(state, 120, true), "Too many wrong passwords. Try again in 2 minutes.")
assert.equal(Lock.waitText(1), "Try again in 1 second.")
assert.equal(Lock.waitText(61), "Try again in 2 minutes.")
assert.equal(Lock.hint(Lock.secured(Lock.lock(Lock.initial())), 0, true), "Caps Lock is on")

assert.equal(Lock.capsLock(false, "A", false), true)
assert.equal(Lock.capsLock(true, "a", false), false)
assert.equal(Lock.capsLock(true, "a", true), true)
assert.equal(Lock.capsLock(true, "7", false), true, "digits say nothing")
assert.equal(Lock.capsLock(false, "", false), false)
assert.deepEqual(["Ada Lovelace", "ada", "  ", "Đỗ Thị Ánh"].map(Lock.initials), ["AL", "A", "?", "ĐÁ"])

// Requests from logind
assert.equal(Lock.sessionPath("3"), "/org/freedesktop/login1/session/_33")
assert.equal(Lock.sessionPath("c1"), "/org/freedesktop/login1/session/c1")
const event = (line, id = "3") => Lock.loginEvent(line, id)
const manager = "/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep "
assert.deepEqual([event(manager + "(true,)"), event(manager + "(false,)")], ["sleep", "wake"])
const session = "/org/freedesktop/login1/session/_33: org.freedesktop.login1.Session."
assert.deepEqual([event(session + "Lock ()"), event(session + "Unlock ()")], ["lock", "unlock"])
assert.equal(event(session + "Unlock ()", "33"), "")
assert.equal(event(session + "Unlock ()", ""), "", "without a session id nothing unlocks")
assert.equal(event("x " + session + "Unlock ()"), "")
EOL
  pass "lock rules"
else
  skip "lock rules" "node not found"
fi

# --- run ---------------------------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "lock against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi

mkdir -p "$TMP/home" "$TMP/run" "$TMP/data"
: >"$TMP/login-events"
program gdbus <<<"#!/bin/bash
exec tail -n 0 -f '$TMP/login-events'"
program systemd-inhibit <<<"#!/bin/bash
# One that ends late must not remove the file of the next one.
trap '[[ \$(cat \"$TMP/inhibit\") != \$\$ ]] || rm -f \"$TMP/inhibit\"; sleep 0.5; exit' TERM
echo \$\$ >'$TMP/inhibit'
while :; do sleep 0.05; done"
program getent <<<'#!/bin/bash
echo "ada:x:1000:1000:Ada Lovelace,,,:/home/ada:/bin/bash"'
rm "$TMP/bin/quickshell" "$TMP/bin/hyprctl"
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"

run() {
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
    HOME="$TMP/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_RUNTIME_DIR="$TMP/run" \
    XDG_SESSION_ID=1 HYPRLAND_INSTANCE_SIGNATURE=session-1 \
    TOM_PATH="$PROJECT_ROOT" PATH="$TMP/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
    "$PYTHON" "shell/tests/$1" "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"}
}
run lock.py || fail "lock against stubs"

# A shell that starts in a locked session covers the screen again, but one
# that starts in another session does not.
printf 'session-1' >"$TMP/run/tom-locked"
run lock_restart.py || fail "restart while locked"
pass "s0-lock"
