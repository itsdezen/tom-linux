#!/bin/bash
# S0 (device pickers) — the rules of the Wi-Fi, Bluetooth, sound and power
# pickers, the Wi-Fi helper with a stand-in for nmcli, and, where PySide6 is
# available, the pickers themselves against stubs. No real device is touched;
# what needs one is listed in docs/architecture.md.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }

bash -n shell/services/wifi-join.sh
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning shell/services/wifi-join.sh
fi

# --- the Wi-Fi helper ----------------------------------------------------------
# A NetworkManager that knows "Known" and is in range of everything but "Attic".
# The right password is always "purrpurrpurr".
program nmcli <<EOF2
#!/bin/bash
echo "nmcli \$*" >>"$TMP/calls"
case "\$*" in
  "-g UUID,TYPE connection show") echo "u-known:802-11-wireless"; echo "u-cable:802-3-ethernet" ;;
  "-g 802-11-wireless.ssid connection show u-known") echo "Known" ;;
  "-g 802-11-wireless-security.key-mgmt connection show u-known") echo "sae" ;;
  "-t general permissions") echo "org.freedesktop.NetworkManager.settings.modify.system:auth" ;;
  *"connection add"*) [[ \$* == *" ssid Attic "* ]] && : >"$TMP/attic"; : ;;
  "device monitor") exec tail -n 0 -f "$TMP/monitor" ;;
  *"connection up"*)
    secret=\$(cat /dev/fd/3)
    if [[ -e "$TMP/attic" ]]; then
      rm "$TMP/attic"
      echo "Error: Connection activation failed: The Wi-Fi network could not be found"; exit 4
    elif [[ \$secret == "802-11-wireless-security.psk:purrpurrpurr" || \$secret == "802-11-wireless-security.psk:" ]]; then
      exit 0
    fi
    for _ in 1 2; do sleep 0.1; echo "wlan0: connecting (need authentication)" >>"$TMP/monitor"; done
    exec sleep 20 ;;
esac
EOF2
program uuidgen <<<'#!/bin/bash
echo u-new'
: >"$TMP/monitor"
join() {
  local password=$1
  shift
  : >"$TMP/calls"
  PATH="$TMP/bin:$PATH" bash shell/services/wifi-join.sh "$@" <<<"$password" 2>/dev/null || true
}
assert_eq "$(join purrpurrpurr New)" connected "a new network"
assert_contains "$(cat "$TMP/calls")" "connection add save yes" "it is saved"
assert_contains "$(cat "$TMP/calls")" "connection.permissions user:" "for this user, without an administrator"
assert_eq "$(join purrpurrpurr --once --hidden New)" connected "a hidden network, once"
assert_contains "$(cat "$TMP/calls")" "connection add save no" "it is not saved"
assert_contains "$(cat "$TMP/calls")" "802-11-wireless.hidden yes" "it is searched for by name"
assert_eq "$(join wrongwrong New)" password "a wrong password"
assert_contains "$(cat "$TMP/calls")" "connection delete u-new" "its profile is removed"
if grep -q wrongwrong "$TMP/calls"; then fail "the password is on a command line"; fi
assert_eq "$(join wrongwrong Known)" password "a wrong password for a known network"
if grep -q "connection delete" "$TMP/calls"; then fail "a known network must stay"; fi
assert_eq "$(join purrpurrpurr Known)" connected "a new password for a known network"
assert_contains "$(cat "$TMP/calls")" "802-11-wireless-security.key-mgmt sae" "the kind of security stays"
assert_eq "$(join purrpurrpurr Attic)" missing "a network out of range"
assert_eq "$(join '' Open)" connected "an open network"
for bad in "" "--nope x" "a b"; do
  # shellcheck disable=SC2086
  if PATH="$TMP/bin:$PATH" bash shell/services/wifi-join.sh $bad </dev/null >/dev/null 2>&1; then fail "arguments: $bad"; fi
done
pass "Wi-Fi helper"

# --- rules -------------------------------------------------------------------
if command -v node >/dev/null; then
  TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "picker rules"
const assert = require("assert/strict")
const model = name => require(`${process.env.TOM_ROOT}/shell/models/${name}.js`)
const Network = model("NetworkModel"), Bluetooth = model("BluetoothModel"), Controls = model("ControlsModel")

// --- Wi-Fi ---
const net = (name, strength, extra) => ({ name, strength, security: "password", known: false, connected: false, changing: false, ...extra })
const names = list => list.map(item => item.name)
assert.deepEqual([0, 0.24, 0.25, 0.5, 0.75, 1, NaN].map(Network.bars), [1, 1, 2, 3, 4, 4, 1])
const list = Network.list([net("b", 0.8), net("a", 0.9), net("far", 0.1), net("saved", 0.1, { known: true }), net("on", 0.3, { connected: true }),
  net("", 0.9), net("far", 0.6), net("constructor", 0.2)])
assert.deepEqual(names(list), ["on", "saved", "a", "b", "far", "constructor"])
assert.equal(Network.find(list, "far").strength, 0.6, "the strongest of several access points counts")
assert.deepEqual(names(Network.list([net("a", 0.80), net("b", 0.78)])), names(Network.list([net("a", 0.77), net("b", 0.99)])),
  "small changes of strength do not move rows")
const choice = (extra, base) => Network.choice(net("x", 1, extra))
assert.equal(choice({ known: true }), "connect")
assert.equal(choice({ security: "open" }), "connect")
assert.equal(choice({}), "ask")
assert.equal(choice({ security: "enterprise" }), "unsupported")
assert.equal(choice({ security: "enterprise", known: true }), "connect")
assert.equal(choice({ connected: true }), "none")
assert.equal(choice({ changing: true }), "none")
assert.equal(Network.choice(null), "none")
assert.ok(Network.passwordProblem("1234567"))
assert.equal(Network.passwordProblem("12345678"), "")
assert.equal(Network.passwordProblem("a".repeat(63)), "")
assert.equal(Network.passwordProblem("a".repeat(64)), "", "a key in hexadecimal")
assert.ok(Network.passwordProblem("z".repeat(64)))
assert.ok(Network.passwordProblem("12345678\nx"))
for (const reason of ["password", "saved", "missing", "unsupported", "failed", ""]) {
  assert.match(Network.failure(reason, "Cat"), /^[A-Z\u201c].*\.$/, reason)
}

// --- Bluetooth ---
const device = (name, extra) => ({ address: name, name, icon: "", connected: false, paired: false, busy: false, battery: -1, ...extra })
const groups = Bluetooth.groups([device("z"), device("Ears", { paired: true }), device("Mouse", { paired: true, connected: true }),
  device("AA-BB-CC-DD-EE-FF"), device(""), device("a")])
assert.deepEqual([names(groups.mine), names(groups.nearby)], [["Mouse", "Ears"], ["a", "z"]])
assert.equal(Bluetooth.detail(device("x", { connected: true, battery: 0.805 })), "Connected, 81%")
assert.equal(Bluetooth.detail(device("x", { connected: true })), "Connected")
assert.equal(Bluetooth.isAudio(device("x", { icon: "audio-headset" })), true)
assert.equal(Bluetooth.isAudio(device("x")), false)

// What bluetoothctl prints, whole and in every possible pair of pieces.
const prompt = text => `\x1b[0;94m[bluetooth]\x1b[0m# \r\x1b[K\x1b[0;91m[agent]\x1b[0m ${text}`
const cases = [
  [prompt("Confirm passkey 012345 (yes/no): "), "confirm", "012345"],
  [prompt("Enter PIN code: "), "pin", ""],
  [prompt("Enter passkey (number in 0-999999): "), "passkey", ""],
  [prompt("Accept pairing (yes/no): "), "accept", ""],
  [prompt("Authorize service 0000110b-0000-1000-8000-00805f9b34fb (yes/no): "), "accept", ""],
  [prompt("PIN code: 4711\n"), "show", "4711"],
  [prompt("Passkey: 001234\n"), "show", "001234"],
  ["Request canceled\n", "cancel", ""],
  ["\x1b[0;94m[bluetooth]\x1b[0m# Agent registered\n", "ready", ""]
]
for (const [text, kind, code] of cases) {
  for (let cut = 0; cut <= text.length; cut++) {
    const first = Bluetooth.read("", text.slice(0, cut)), second = Bluetooth.read(first.rest, text.slice(cut))
    assert.deepEqual([...first.requests, ...second.requests], [{ kind, code }], `${kind} cut at ${cut}`)
  }
}
const noise = "[NEW] Device 00:00 Enter PIN code: \nDefault agent request successful\n"
assert.deepEqual(Bluetooth.read("", noise).requests, [], "a device's name cannot ask a question")
assert.ok(Bluetooth.read("", "x".repeat(5000)).rest.length <= 400)

const ask = kind => ({ kind, code: "" })
assert.equal(Bluetooth.reply(ask("confirm"), true, ""), "yes")
assert.equal(Bluetooth.reply(ask("accept"), false, ""), "no")
assert.equal(Bluetooth.reply(ask("pin"), true, "0042"), "0042")
assert.equal(Bluetooth.reply(ask("pin"), true, "1\nremove x"), "", "an answer is one line")
assert.equal(Bluetooth.reply(ask("passkey"), true, "77"), "77")
assert.equal(Bluetooth.reply(ask("passkey"), false, "77"), "")
assert.equal(Bluetooth.reply(ask("show"), true, ""), null)
assert.ok(Bluetooth.answerProblem(ask("passkey"), "1234567"))
assert.ok(Bluetooth.answerProblem(ask("pin"), ""))
for (const kind of ["confirm", "accept", "pin", "passkey", "show"]) assert.match(Bluetooth.question(ask(kind), "Cat"), /\u201cCat\u201d/)

// --- sound ---
const node = (id, label, extra) => ({ id, name: "n" + id, label, sink: true, stream: false, audio: true, ...extra })
const nodes = [node(1, "Speakers"), node(2, "Headset"), node(3, "App", { stream: true }), node(4, "Microphone", { sink: false }), node(5, "Video", { audio: false }), node(6, "")]
assert.deepEqual(Controls.soundDevices(nodes, true, 1), [{ id: 2, label: "Headset", active: false }, { id: 6, label: "n6", active: false }, { id: 1, label: "Speakers", active: true }])
assert.equal(Controls.nextDevice(Controls.soundDevices(nodes, true, 1)).id, 2, "after the last output comes the first")
assert.equal(Controls.nextDevice(Controls.soundDevices(nodes, true, 2)).id, 6)
assert.equal(Controls.nextDevice([{ id: 1, active: true }]), null, "one output has no next")
assert.equal(Controls.nextDevice([]), null)
assert.deepEqual(Controls.soundDevices(nodes, false, 4).map(row => row.id), [4])
EOL
  pass "picker rules"
else
  skip "picker rules" "node not found"
fi

# --- run ---------------------------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "pickers against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi

# bluetoothctl says what the test writes, and what it hears is kept.
rm "$TMP/calls"
: >"$TMP/bluetooth-heard"
program bluetoothctl <<EOF2
#!/bin/bash
echo "bluetoothctl \$*" >>"$TMP/calls"
trap 'kill \$talk 2>/dev/null; exit' TERM
while :; do
  if [[ -s "$TMP/bluetooth-says" ]]; then cat "$TMP/bluetooth-says"; : >"$TMP/bluetooth-says"; fi
  sleep 0.05
done &
talk=\$!
sleep 0.2
echo "Agent registered"
while IFS= read -r line; do printf '%s\n' "\$line" >>"$TMP/bluetooth-heard"; done
kill \$talk
EOF2
program powerprofilesctl <<<'#!/bin/bash'
mkdir -p "$TMP/home" "$TMP/data"
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
  HOME="$TMP/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_RUNTIME_DIR="$TMP" XDG_SESSION_ID=1 \
  TOM_PATH="$PROJECT_ROOT" PATH="$TMP/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/pickers.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "pickers against stubs"
pass "s0-pickers"
