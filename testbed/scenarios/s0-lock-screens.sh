#!/bin/bash
# S0 (lock on several screens) — which screen asks for the password, sizes, and
# plugging screens in and out while locked. The rules need Node, the run
# against stubs PySide6. How the desktop moves the keyboard between screens
# needs a Hyprland session; see docs/architecture.md.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

if command -v node >/dev/null; then
  TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "lock screen rules"
const assert = require("assert/strict")
const Lock = require(`${process.env.TOM_ROOT}/shell/models/LockModel.js`)
const [a, b, c] = [{ a: 1 }, { b: 1 }, { c: 1 }]
assert.equal(Lock.mainScreen([], null, null), null)
assert.equal(Lock.mainScreen([], a, a), null)
assert.equal(Lock.mainScreen([a, b], null, null), a, "the first, if none has the keyboard")
assert.equal(Lock.mainScreen([a, b], b, a), b, "the one with the keyboard")
assert.equal(Lock.mainScreen([a, b], null, b), b, "it stays when the keyboard is elsewhere")
assert.equal(Lock.mainScreen([a, b], c, b), b, "an unplugged screen is not chosen")
assert.equal(Lock.mainScreen([a, b], null, c), a)

for (const [width, height] of [[1920, 1080], [1280, 800], [3840, 2160]]) {
  const sizes = Lock.layout(width, height, 240)
  assert.deepEqual([sizes.scale, sizes.personTop, sizes.personWidth, sizes.picture], [1, Math.round(height * 0.56), 300, 84], "usual screens look the same")
}
for (let width = 320; width <= 5120; width += 160) for (let height = 320; height <= 2880; height += 80) {
  const sizes = Lock.layout(width, height, 240)
  assert.ok(sizes.personTop + 240 <= height && sizes.personWidth < width && sizes.clockTop < sizes.personTop, `${width} x ${height}`)
}
EOL
  pass "lock screen rules"
else
  skip "lock screen rules" "node not found"
fi

PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "lock on several screens against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi
mkdir -p "$TMP/home" "$TMP/run" "$TMP/data"
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT -u XDG_SESSION_ID \
  HOME="$TMP/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_RUNTIME_DIR="$TMP/run" \
  HYPRLAND_INSTANCE_SIGNATURE=session-1 TOM_PATH="$PROJECT_ROOT" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/lock_screens.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "lock on several screens against stubs"

pass "s0-lock-screens"
