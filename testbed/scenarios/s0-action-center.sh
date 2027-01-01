#!/bin/bash
# S0 (Action Center) — its rules, and, where PySide6 is available, the Action
# Center itself against stubs and stand-ins for rfkill, brightnessctl and
# hyprsunset. What needs a real session is in docs/architecture.md.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }

if command -v node >/dev/null; then
  TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "Action Center rules"
const assert = require("assert/strict")
const model = name => require(`${process.env.TOM_ROOT}/shell/models/${name}.js`)
const Controls = model("ControlsModel"), Calendar = model("CalendarModel"), Focus = model("FocusModel"), Surface = model("SurfaceModel")

// --- pages ---
assert.equal(Surface.resolve("wifi", { launcher: "list", notifications: { center: "action-center" } }), "action-center")
assert.equal(Surface.page("wifi"), "wifi")
assert.equal(Surface.page("action-center"), "")
assert.equal(Surface.page("constructor"), "")

// --- screen ---
assert.deepEqual(Controls.backlight("intel_backlight,backlight,600,50%,1200\n"), { name: "intel_backlight", level: 0.5 })
for (const text of ["", "x", "led,leds,1,50%,2", "a,backlight,1,1%,0", "a,backlight,x,1%,5"]) assert.equal(Controls.backlight(text), null, text)
assert.deepEqual([-1, 0, 0.004, 0.5, 2].map(Controls.backlightPercent), [1, 1, 1, 50, 100])

// --- airplane mode ---
const radio = (id, blocked, switched) => ({ id, type: "wlan", blocked, switched: !!switched })
const parsed = Controls.radios('{"rfkilldevices":[{"id":0,"type":"wlan","device":"phy0","soft":"unblocked","hard":"unblocked"},{"id":3,"type":"bluetooth","device":"hci0","soft":"blocked","hard":"blocked"}]}')
assert.deepEqual(parsed, [radio("0", false), { id: "3", type: "bluetooth", blocked: true, switched: true }])
for (const text of ["", "null", "[]", "{}", '{"a":1}']) assert.deepEqual(Controls.radios(text), [], text)
assert.equal(Controls.airplane([]), false, "no radios is not airplane mode")
assert.equal(Controls.airplane([radio("0", true), radio("1", false)]), false)
assert.equal(Controls.airplane([radio("0", true), radio("1", false, true)]), true)
assert.deepEqual(Controls.radiosOn([radio("0", true), radio("1", false)]), ["1"])
assert.deepEqual(Controls.radiosToRestore([radio("0", true), radio("1", true)], ["1", "gone"]), ["1"])
assert.deepEqual(Controls.radiosToRestore([radio("0", true), radio("1", true)], []), ["0", "1"])

// --- media ---
const player = (id, playing, title = "t") => ({ id, playing, title })
assert.equal(Controls.player([], null), null)
assert.equal(Controls.player([player("a", false), player("b", true)], null), "b")
assert.equal(Controls.player([player("a", true), player("b", true)], "b"), "b", "two that play do not fight")
assert.equal(Controls.player([player("a", false), player("b", false)], "b"), "b")
assert.equal(Controls.player([player("a", true), player("b", false)], "b"), "a")
assert.equal(Controls.player([player("a", false, "")], null), null, "nothing to show")

// --- updates ---
assert.deepEqual(['{"count":3}', '{"count":-1}', '{"count":"3"}', "", "null", "{"].map(Controls.updateCount), [3, 0, 0, 0, 0, 0])

// --- calendar ---
const days = weeks => weeks.flat().filter(cell => cell.inside).map(cell => cell.day)
for (let month = 0; month < 12; month++) for (let first = 0; first < 7; first++) {
  const weeks = Calendar.weeks(2028, month, first)
  assert.equal(weeks.length, 6)
  assert.deepEqual(days(weeks), Array.from({ length: new Date(2028, month + 1, 0).getDate() }, (_, day) => day + 1))
  const cell = weeks[1][0]
  assert.equal(new Date(cell.year, cell.month, cell.day).getDay(), first)
}
assert.deepEqual(Calendar.shift(2026, 11, 1), { year: 2027, month: 0 })
assert.deepEqual(Calendar.shift(2026, 0, -1), { year: 2025, month: 11 })
assert.deepEqual(Calendar.weekdays(1), [1, 2, 3, 4, 5, 6, 0])
assert.equal(Calendar.isSame({ day: 5, month: 0, year: 2026 }, new Date(2026, 0, 5, 23, 59)), true)
assert.equal(Calendar.isSame({ day: 5, month: 1, year: 2026 }, new Date(2026, 0, 5)), false)

// --- arrow keys: two tiles, a wide slider, three buttons ---
const at = (x, y, width) => ({ x, y, width, height: 10 })
const rects = [at(0, 0, 50), at(60, 0, 50), at(0, 20, 110), at(0, 40, 30), at(40, 40, 30), at(80, 40, 30)]
const go = (from, direction) => Focus.next(rects, from, direction)
assert.deepEqual([go(0, "right"), go(1, "left"), go(0, "down"), go(1, "down"), go(2, "up")], [1, 0, 2, 2, 0])
assert.equal(go(2, "down"), 4, "the nearest of a row")
assert.deepEqual([go(0, "up"), go(0, "left"), go(5, "right"), go(5, "down")], [0, 0, 5, 5], "the edges hold")
const row = [at(80, 0, 20), at(0, 20, 110), at(80, 20, 20)]
assert.equal(Focus.next(row, 0, "down"), 1, "a row before the button in it")
assert.deepEqual([Focus.next(row, 1, "right"), Focus.next(row, 2, "left"), Focus.next(row, 2, "up")], [2, 1, 0])
assert.equal(go(-1, "down"), 0)
assert.equal(Focus.next([], -1, "down"), -1)
EOL
  pass "Action Center rules"
else
  skip "Action Center rules" "node not found"
fi

# --- run ---------------------------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "Action Center against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi

# Three radios, the last one off from the start.
printf '%s\n' unblocked unblocked blocked >"$TMP/radios"
program rfkill <<EOF2
#!/bin/bash
echo "rfkill \$*" >>"$TMP/calls"
state=()
while IFS= read -r line; do state+=("\$line"); done <"$TMP/radios"
case "\$1" in
  --json)
    printf '{"rfkilldevices":['
    for id in 0 1 2; do
      ((id)) && printf ','
      printf '{"id":%s,"type":"wlan","soft":"%s","hard":"unblocked"}' "\$id" "\${state[id]}"
    done
    echo ']}' ;;
  block) printf '%s\n' blocked blocked blocked >"$TMP/radios" ;;
  unblock) shift; for id; do state[id]=unblocked; done; printf '%s\n' "\${state[@]}" >"$TMP/radios" ;;
esac
EOF2
echo 50 >"$TMP/backlight"
program brightnessctl <<EOF2
#!/bin/bash
echo "brightnessctl \$*" >>"$TMP/calls"
if [[ \$1 == -m ]]; then echo "panel,backlight,\$(<"$TMP/backlight"),x%,100"; exit; fi
sleep 0.05
value=\${*: -1}
echo "\${value%\%}" >"$TMP/backlight"
EOF2
program hyprsunset <<EOF2
#!/bin/bash
echo "hyprsunset \$*" >>"$TMP/calls"
trap 'echo "hyprsunset ended" >>"$TMP/calls"; exit' TERM
while :; do sleep 0.05; done
EOF2
program powerprofilesctl <<<'#!/bin/bash'
mkdir -p "$TMP/home" "$TMP/data"
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
  HOME="$TMP/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_RUNTIME_DIR="$TMP" XDG_SESSION_ID=1 \
  TOM_PATH="$PROJECT_ROOT" PATH="$TMP/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/action_center.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "Action Center against stubs"
pass "s0-action-center"
