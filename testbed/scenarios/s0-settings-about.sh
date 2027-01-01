#!/bin/bash
# S0 (about) — `tom system info` against made-up computers; and, where PySide6
# is available, the Updates, About, Network and Bluetooth pages of Settings
# against stubs with the real tom. TOM_QML_PYTHON and TOM_QML_SHOTS work as in
# s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/bin" "$TMP/answers" "$TMP/data/applications"

bash -n bin/tom-system-info
if command -v shellcheck >/dev/null; then shellcheck --severity=warning -x bin/tom-system-info; fi

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }
jq_dir=$(dirname "$(command -v jq)")
TOM_PATHS=$TMP/bin:$jq_dir:/usr/bin:/bin

# --- a complete computer -----------------------------------------------------
PC=$TMP/pc
mkdir -p "$PC/proc/sys/kernel" "$PC/sys/class/dmi/id" "$PC/sys/bus/pci/devices/0000:00:02.0"
echo 7.4.0-test >"$PC/proc/sys/kernel/osrelease"
echo "267000.52 900.1" >"$PC/proc/uptime"
for n in 0 1 2 3; do printf 'processor\t: %s\nmodel name\t: Cat Core 3000\n\n' "$n"; done >"$PC/proc/cpuinfo"
printf 'MemTotal:       16777216 kB\nMemFree: 1 kB\n' >"$PC/proc/meminfo"
echo Purr >"$PC/sys/class/dmi/id/sys_vendor"
echo "Nap Book 9" >"$PC/sys/class/dmi/id/product_name"
echo SERIAL123 >"$PC/sys/class/dmi/id/product_serial"
echo 0x030000 >"$PC/sys/bus/pci/devices/0000:00:02.0/class"
echo 0x8086 >"$PC/sys/bus/pci/devices/0000:00:02.0/vendor"
echo 0x1234 >"$PC/sys/bus/pci/devices/0000:00:02.0/device"
# shellcheck disable=SC2016 # it must stay text
printf 'NAME=x\nPRETTY_NAME="Test Arch"\nID=$(touch %s/ran)\n' "$TMP" >"$PC/os-release"

program hyprctl <<<'#!/bin/bash
[[ $* == "version -j" ]] && echo "{\"version\": \"0.57.2\", \"tag\": \"v0.57.2\"}"'
program quickshell <<<'#!/bin/bash
[[ $* == --version ]] && echo "Quickshell 0.3.2 (revision , distributed by Arch Linux)"'
program lspci <<<'#!/bin/bash
[[ $* == *"-d 8086:1234"* ]] && echo "00:02.0 \"VGA compatible controller\" \"Intel Corporation\" \"Whisker Graphics\" -r01 \"Purr\" \"x\""'

info() {
  local world=$1
  shift
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT -u TOM_IMAGE_ROOT HOME="$TMP/home" PATH="${INFO_PATH:-$TOM_PATHS}" \
    TOM_PROC_ROOT="$world/proc" TOM_SYS_ROOT="$world/sys" TOM_OS_RELEASE="$world/os-release" bin/tom system info "$@"
}
if ((EUID == 0)); then
  skip "made-up computers" "root ignores fixture roots"
else
  assert_eq "$(info "$PC" --json | jq -c '[.tom, .base, .kernel, .uptime_seconds, .desktop]')" \
    "[\"$(cat VERSION)\",\"Test Arch\",\"7.4.0-test\",267000,{\"hyprland\":\"0.57.2\",\"quickshell\":\"0.3.2\"}]" "versions"
  assert_eq "$(info "$PC" --json | jq -c '.hardware | [.model, .processor, .threads, .memory_bytes, .graphics]')" \
    '["Purr Nap Book 9","Cat Core 3000",4,17179869184,[{"name":"Intel Corporation Whisker Graphics","driver":null}]]' "hardware"
  [[ ! -e $TMP/ran ]] || fail "os-release is data, not a program"
  out=$(info "$PC")
  assert_contains "$out" "Graphics: Intel Corporation Whisker Graphics (no driver)" "in words"
  [[ $out != *SERIAL* && $out != *"$(id -un)"* && $out != *"$(uname -n)"* ]] || fail "the report names nobody"
  pass "a complete computer"

  # --- one that says little --------------------------------------------------
  BARE=$TMP/bare
  mkdir -p "$BARE/proc" "$BARE/sys/class/dmi/id"
  echo "To Be Filled By O.E.M." >"$BARE/sys/class/dmi/id/product_name"
  echo "System manufacturer" >"$BARE/sys/class/dmi/id/sys_vendor"
  mkdir -p "$TMP/none"
  assert_eq "$(INFO_PATH=$jq_dir:/usr/bin:/bin info "$BARE" --json |
    jq -c '[.base, .kernel, .uptime_seconds, .hardware.model, .hardware.processor, .hardware.threads, .hardware.memory_bytes, .hardware.disk, .hardware.graphics]')" \
    '[null,null,null,null,null,null,null,null,[]]' "what is not known is null, never made up"
  if out=$(info "$BARE" | grep -E 'null|To Be|manufacturer|: *$'); then fail "empty rows: $out"; fi
  mkdir -p "$BARE/proc/device-tree"
  printf 'Whisker Board Rev 2\0' >"$BARE/proc/device-tree/model"
  assert_eq "$(info "$BARE" --json | jq -r .hardware.model)" "Whisker Board Rev 2" "boards without DMI"
  pass "a computer that says little"
fi
if bin/tom system info --nope 2>/dev/null; then fail "unknown argument"; fi

if command -v node >/dev/null; then
  TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "words of the About page"
const assert = require("assert/strict")
const System = require(`${process.env.TOM_ROOT}/shell/models/SystemModel.js`)
assert.deepEqual([512, 1536, 17179869184, 500107862016].map(System.size), ["512 bytes", "1.5 KiB", "16 GiB", "466 GiB"])
assert.deepEqual([30, 60, 3660, 7200, 90000, 267000].map(System.duration), ["0 minutes", "1 minute", "1 hour, 1 minute", "2 hours", "1 day, 1 hour", "3 days, 2 hours"])
const empty = { tom: null, base: null, kernel: null, architecture: "x86_64", uptime_seconds: null, desktop: { hyprland: null, quickshell: null },
  hardware: { model: null, virtual_machine: true, processor: null, threads: null, memory_bytes: null, graphics: [], disk: null }, hints: [] }
assert.deepEqual(System.about(empty, ""), [
  { title: "System", rows: [{ title: "Architecture", detail: "x86_64" }] },
  { title: "Hardware", rows: [{ title: "Computer", detail: "virtual machine" }] }], "unknown facts and empty groups are left out")
assert.deepEqual(System.about({ ...empty, desktop: { hyprland: "0.40", quickshell: "0.3" } }, "Tom Dark")
  .find(group => group.title === "Desktop").rows.map(row => row.title), ["Hyprland", "Quickshell", "Theme"], "the desktop group has no style row")
EOL
  pass "words of the About page"
else
  skip "words of the About page" "node not found"
fi

# --- the pages ---------------------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ((EUID == 0)) || ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "the pages against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON, and a user other than root"
  exit 0
fi
for name in checkupdates pacman nmcli; do
  program "$name" <<EOF2
#!/bin/bash
echo "$name \$*" >>"$TMP/calls"
[[ $name != pacman || \$* == -Q ]] || exit 1
code=\$(cat "$TMP/answers/$name.code" 2>/dev/null || echo 0)
if ((code == 1)); then cat "$TMP/answers/$name" >&2; else cat "$TMP/answers/$name" 2>/dev/null; fi
exit "\$code"
EOF2
done
program snapper <<EOF2
#!/bin/bash
echo "snapper \$*" >>"$TMP/calls"
if [[ -e $TMP/answers/snapper ]]; then
  cat "$TMP/answers/snapper"
  exit 1
elif [[ \$* == *" status 1..0" ]]; then
  printf '%s\n' "+..... /new" "-..... /gone" "c..... /a" "c..... /b"
else
  echo '{"root": [{"number": 0, "date": "", "description": "current", "type": "single"},
    {"number": 1, "date": "2026-12-27 18:58:02", "description": "before update", "type": "single"},
    {"number": 2, "date": "2026-12-28 09:12:40", "description": "nap time", "type": "single"}]}'
fi
EOF2
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT -u TOM_IMAGE_ROOT \
  HOME="$TMP/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" \
  TOM_PROC_ROOT="$PC/proc" TOM_SYS_ROOT="$PC/sys" TOM_OS_RELEASE="$PC/os-release" PATH="$TMP/bin:$PATH" \
  TOM_PATH="$PROJECT_ROOT" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/settings_system.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "the pages against stubs"

pass "s0-settings-about"
