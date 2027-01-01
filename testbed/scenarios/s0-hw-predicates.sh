#!/bin/bash
# S0 (hardware predicates) — GPU/DMI/device-tree/class predicate fixture matrix.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

assert_file "$PROJECT_ROOT/testbed/fixtures/hardware/predicate-cases.json"
assert_file "$PROJECT_ROOT/testbed/lib/hw-fixture-runner.py"

if (( EUID == 0 )); then
  skip "hardware predicate fixture matrix" "root ignores fixture roots; run fast as an unprivileged user"
else
  if ! predicate_out=$(python3 "$PROJECT_ROOT/testbed/lib/hw-fixture-runner.py" predicates); then
    printf '%s\n' "$predicate_out" >&2
    fail "hardware predicate fixture cases"
  fi
  printf '%s\n' "$predicate_out"
  pass "hardware predicates match the fixture matrix"
fi

# Pure classification and node selection, also for cases the CLI fixtures cannot
# observe through a single stubbed renderer name.
PYTHONDONTWRITEBYTECODE=1 python3 -B - "$PROJECT_ROOT/lib/tom/software_rendering.py" <<'PY'
import importlib.machinery
import importlib.util
import os
import sys
import tempfile

loader = importlib.machinery.SourceFileLoader("software_rendering", sys.argv[1])
spec = importlib.util.spec_from_loader(loader.name, loader)
detector = importlib.util.module_from_spec(spec)
loader.exec_module(detector)

for name in ("llvmpipe (LLVM 21.1.0, 128 bits)", "softpipe", "Software Rasterizer", "LLVMPIPE"):
    assert detector.is_software(name), name
for name in ("Apple M2 (G14G B1)", "AMD Radeon 780M (radeonsi, gfx1103_r1, LLVM 21.1.0, DRM 3.64)",
             "Mesa Intel(R) Graphics (LNL)", "virgl (Mesa Intel(R) Graphics (LNL))"):
    assert not detector.is_software(name), name

def fake_sysfs(cards):
    root = tempfile.mkdtemp()
    for card, (boot_vga, render) in cards.items():
        os.makedirs(f"{root}/{card}/device/drm/{card}")
        if render:
            os.makedirs(f"{root}/{card}/device/drm/{render}")
        if boot_vga is not None:
            with open(f"{root}/{card}/device/boot_vga", "w") as f:
                f.write(f"{boot_vga}\n")
    return root

none = fake_sysfs({})
pick = lambda nodes, sysfs=none, environ={}: detector.pick_node(["/dev/dri/" + n for n in nodes], sysfs, environ)
assert pick(["card1", "renderD128"]) == "/dev/dri/renderD128"
assert pick(["card1", "card0"]) == "/dev/dri/card0"
assert pick(["card10", "card2"]) == "/dev/dri/card2", "cards sort by number"
assert pick(["renderD129", "renderD1280"]) == "/dev/dri/renderD129"
assert pick(["by-path"]) is None
assert pick([]) is None

hybrid = fake_sysfs({"card0": (0, "renderD128"), "card1": (1, "renderD129")})
nodes = ["card0", "card1", "renderD128", "renderD129"]
assert pick(nodes, hybrid) == "/dev/dri/renderD129"
assert pick(nodes, hybrid, {"AQ_DRM_DEVICES": "/dev/dri/card0:/dev/dri/card1"}) == "/dev/dri/renderD128"
assert pick(nodes, hybrid, {"AQ_DRM_DEVICES": "/dev/dri/missing:/dev/dri/card0"}) == "/dev/dri/renderD128", "a missing AQ_DRM_DEVICES entry is skipped"

os.makedirs(f"{hybrid}/card0-eDP-1")
with open(f"{hybrid}/card0-eDP-1/status", "w") as f:
    f.write("connected\n")
assert pick(nodes, hybrid) == "/dev/dri/renderD128"

apple = fake_sysfs({"card1": (None, "renderD128"), "card2": (None, None)})
assert pick(["card1", "card2", "renderD128"], apple, {"AQ_DRM_DEVICES": "/dev/dri/card2"}) == "/dev/dri/renderD128"
assert pick(["card2"], apple, {"AQ_DRM_DEVICES": "/dev/dri/card2"}) == "/dev/dri/card2"
PY
pass "software-rendering matches Hyprland renderer classification and DRM node selection"

# Root ignores fixture path overrides for individual predicates too.
root_runner=()
if (( EUID != 0 )); then
  if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true 2>/dev/null; then
    root_runner=(unshare --user --map-root-user)
  fi
fi

if (( EUID == 0 )) || (( ${#root_runner[@]} > 0 )); then
  fixture="$TMP/root-fixture"
  mkdir -p "$fixture/sys/class/dmi/id" "$fixture/sys/bus/pci/devices/0000:00:00.0"
  printf 'TOM_FIXTURE_ONLY_PRODUCT\n' >"$fixture/sys/class/dmi/id/product_name"
  printf '0xdead\n' >"$fixture/sys/bus/pci/devices/0000:00:00.0/vendor"
  printf '0xbeef\n' >"$fixture/sys/bus/pci/devices/0000:00:00.0/device"
  printf '0x030000\n' >"$fixture/sys/bus/pci/devices/0000:00:00.0/class"

  if env TOM_SYS_ROOT="$fixture/sys" "${root_runner[@]}" \
    "$PROJECT_ROOT/bin/tom-hw-match" TOM_FIXTURE_ONLY_PRODUCT; then
    fail "root ignores a fixture DMI root in tom-hw-match"
  fi
  if env TOM_SYS_ROOT="$fixture/sys" TOM_PCI_DEVICES_PATH="$fixture/sys/bus/pci/devices" \
    "${root_runner[@]}" "$PROJECT_ROOT/bin/tom-hw-pci" dead:beef; then
    fail "root ignores fixture PCI paths in tom-hw-pci"
  fi
  if env TOM_SYS_ROOT="$fixture/sys" "${root_runner[@]}" \
    "$PROJECT_ROOT/bin/tom-hw-match-device-tree" apple,j314s; then
    fail "root ignores a fixture device tree in tom-hw-match-device-tree"
  fi
  pass "root ignores fixture path overrides in hardware predicates"
else
  skip "root ignores fixture path overrides in hardware predicates" \
    "no unprivileged user namespaces on this host"
fi

echo
echo "S0 hardware predicate checks passed."
