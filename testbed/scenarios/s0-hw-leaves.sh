#!/bin/bash
# S0 (hardware leaves) — ported leaf inventory, package closure, and targeted
# behavior checks for leaves whose logic is easier to assert directly than
# through a single package-call fixture row.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PATH="$PROJECT_ROOT/bin:$PATH"
export PATH

hardware="$PROJECT_ROOT/install/hardware"
leaves_list="$hardware/leaves.list"
assert_file "$leaves_list"

# Every shipped leaf is listed exactly once in leaves.list; helper scripts are
# explicitly named and excluded. all.sh runs the list.
expected_helpers=$'gb10/memory-watermark.sh\nlenovo/start-yoga-slim7x-remoteprocs.sh\nqualcomm/hibernation-drivers.sh'
listed=$(sed -e 's/[[:space:]]*#.*$//' -e '/^$/d' "$leaves_list" | LC_ALL=C sort)
if [[ -z $listed ]]; then
  fail "leaves.list is empty"
fi
dups=$(printf '%s\n' "$listed" | uniq -d)
[[ -z $dups ]] || fail "leaves.list has duplicate entries: $dups"
listed_count=$(printf '%s\n' "$listed" | wc -l | tr -d ' ')
[[ $listed_count == "116" ]] || fail "expected 116 listed leaves, got $listed_count"
pass "leaves.list lists $listed_count unique leaves"

shipped=$(cd "$hardware" && find . -name '*.sh' ! -name 'all.sh' ! -name 'lib.sh' | sed 's|^\./||' | LC_ALL=C sort)
unlisted=$(LC_ALL=C comm -23 <(printf '%s\n' "$shipped") <(printf '%s\n%s\n' "$listed" "$expected_helpers" | LC_ALL=C sort -u))
[[ -z $unlisted ]] || fail "leaf scripts missing from leaves.list: $unlisted"
missing=$(LC_ALL=C comm -13 <(printf '%s\n' "$shipped") <(printf '%s\n' "$listed"))
[[ -z $missing ]] || fail "leaves.list entries without scripts: $missing"
pass "all hardware leaf scripts are listed or documented helpers"

for leaf in $listed; do
  assert_file "$hardware/$leaf"
done
pass "every listed leaf exists"

# Static package closure: packages named by leaf package helpers must be in
# the offline carrier (hardware candidates or platform package lists).
python3 - "$PROJECT_ROOT" <<'PY'
import re, sys
from pathlib import Path
root = Path(sys.argv[1])
cand = set()
for path in sorted((root / "install").glob("tom-*.packages")):
    if path.name.startswith("tom-x86_64-only"):
        continue
    for line in path.read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            cand.add(line)
missing = set()
for f in (root / "install/hardware").rglob("*.sh"):
    if f.name in ("all.sh", "lib.sh"):
        continue
    text = f.read_text()
    for m in re.finditer(r"tom_hw_pkg_add\s+([^\n]+)", text):
        for tok in re.findall(r'"([^"]+)"|\'([^\']+)\'|([A-Za-z0-9@._+-]+)', m.group(1)):
            val = next(x for x in tok if x)
            if not re.match(r"^[a-z0-9][a-z0-9@._+-]*$", val):
                continue
            if val.startswith("tom-") or val in ("then", "fi", "else", "do", "done", "for", "in"):
                continue
            if val not in cand:
                missing.add((val, str(f.relative_to(root))))
    for m in re.finditer(r"packages\+=\(([^)]+)\)", text):
        for val in m.group(1).split():
            if re.match(r"^[a-z0-9][a-z0-9@._+-]*$", val) and not val.startswith("tom-") and val not in cand:
                missing.add((val, str(f.relative_to(root))))
if missing:
    for val, path in sorted(missing):
        print(f"missing candidate package {val} ({path})", file=sys.stderr)
    sys.exit(1)
print("ok - all leaf-requested packages are in the offline package lists")
PY
pass "hardware leaf packages are covered by candidate lists"

# network.sh retires stock systemd-networkd files and masks wait-online.
net="$TMP/network"
mkdir -p "$net/target/etc/systemd/network"
cat >"$net/target/etc/systemd/network/20-ethernet.network" <<'EOF'
[Match]
Name=en*
[Network]
DHCP=yes
EOF
env TOM_TARGET_ROOT="$net/target" TOM_SERVICE_QUEUE_FILE="$net/services" \
  bash "$hardware/network.sh" >/dev/null
[[ ! -e "$net/target/etc/systemd/network/20-ethernet.network" ]] ||
  fail "network.sh left stock 20-ethernet.network in place"
backup=$(find "$net/target/etc/systemd/network" -maxdepth 1 -type d -name 'tom-networkd-retired-*' -print -quit)
[[ -n $backup && -f "$backup/20-ethernet.network" ]] ||
  fail "network.sh did not move stock networkd file into backup dir"
[[ -L "$net/target/etc/systemd/system/systemd-networkd-wait-online.service" ]] ||
  fail "network.sh did not mask systemd-networkd-wait-online.service"
[[ $(readlink "$net/target/etc/systemd/system/systemd-networkd-wait-online.service") == /dev/null ]] ||
  fail "networkd wait-online mask does not point at /dev/null"
pass "network.sh retires stock networkd files and masks wait-online"

# bluetooth-privacy.sh inserts device privacy once and preserves an explicit
# administrator setting.
priv="$TMP/privacy"
mkdir -p "$priv/target/etc/bluetooth"
printf '[General]\nName = tom\n[Policy]\nReconnectAttempts=1\n' >"$priv/target/etc/bluetooth/main.conf"
env TOM_TARGET_ROOT="$priv/target" TOM_FIRST_INSTALL=1 \
  bash "$hardware/bluetooth-privacy.sh" >/dev/null
[[ $(grep -c '^Privacy = device$' "$priv/target/etc/bluetooth/main.conf") == "1" ]] ||
  fail "bluetooth-privacy.sh did not add Privacy = device"
env TOM_TARGET_ROOT="$priv/target" TOM_FIRST_INSTALL=1 \
  bash "$hardware/bluetooth-privacy.sh" >/dev/null
[[ $(grep -c '^Privacy = device$' "$priv/target/etc/bluetooth/main.conf") == "1" ]] ||
  fail "bluetooth-privacy.sh duplicated Privacy = device on rerun"
printf '[General]\nPrivacy = off\n' >"$priv/target/etc/bluetooth/main.conf"
env TOM_TARGET_ROOT="$priv/target" TOM_FIRST_INSTALL=1 \
  bash "$hardware/bluetooth-privacy.sh" >/dev/null
grep -qx 'Privacy = off' "$priv/target/etc/bluetooth/main.conf" ||
  fail "bluetooth-privacy.sh overwrote explicit Privacy = off"
pass "bluetooth-privacy.sh is idempotent and respects explicit settings"

# fix-fkeys.sh leaves an existing Fn-lock option alone.
fk="$TMP/fkeys"
mkdir -p "$fk/target/etc/modprobe.d"
printf 'options hid_apple fnmode=2\n' >"$fk/target/etc/modprobe.d/hid_apple.conf"
env TOM_TARGET_ROOT="$fk/target" bash "$hardware/fix-fkeys.sh" >/dev/null
[[ ! -e "$fk/target/etc/modprobe.d/tom-toprow.conf" ]] ||
  fail "fix-fkeys.sh wrote toprow config despite existing fn option"
pass "fix-fkeys.sh preserves existing Fn-lock configuration"

# fix-bcm43xx.sh auto-selects the official broadcom-wl-dkms package and the
# matching kernel headers on x86_64 for BCM4352 (14e4:43b1), BCM4360 and
# BCM4331; non-x86_64 queues nothing.
bcm="$TMP/bcm4352"
mkdir -p "$bcm/bin" "$bcm/target"
cat >"$bcm/bin/tom-hw-pci" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$TOM_TEST_PCI_LOG"
case " $* " in *" 14e4:43b1 "*) exit 0 ;; esac
exit 1
EOF
cat >"$bcm/bin/tom-hw-x86" <<'EOF'
#!/bin/bash
exit "${TOM_TEST_X86_STATUS:-0}"
EOF
cat >"$bcm/bin/tom-pkg-add" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$TOM_TEST_PKG_LOG"
EOF
chmod +x "$bcm/bin/tom-hw-pci" "$bcm/bin/tom-hw-x86" "$bcm/bin/tom-pkg-add"
bcm_out=$(env PATH="$bcm/bin:$PROJECT_ROOT/bin:$PATH" TOM_TEST_PCI_LOG="$bcm/pci.log" \
  TOM_TEST_PKG_LOG="$bcm/pkg.log" TOM_TARGET_ROOT="$bcm/target" \
  bash "$hardware/fix-bcm43xx.sh")
assert_contains "$bcm_out" "Detected Broadcom Wi-Fi" "BCM4352 detection message"
assert_eq "$(cat "$bcm/pkg.log")" "broadcom-wl-dkms linux-headers" "BCM4352 queues wl driver and headers"
assert_eq "$(cat "$bcm/target/etc/modules-load.d/tom-bcm43xx.conf")" "wl" "wl loads at boot"
[[ -z $(find "$bcm/target/etc/modprobe.d" -type f 2>/dev/null) ]] ||
  fail "fix-bcm43xx.sh must rely on the package's modprobe blacklist"
assert_contains "$(cat "$bcm/pci.log")" "14e4:43a0 14e4:43a1 14e4:43a2 14e4:4360 14e4:43b1 14e4:43b2 14e4:43b3 14e4:4331" \
  "Broadcom wl PCI family probe"
bcm_arm="$TMP/bcm4352-arm"
mkdir -p "$bcm_arm/bin" "$bcm_arm/target"
cp "$bcm/bin/tom-hw-pci" "$bcm/bin/tom-pkg-add" "$bcm_arm/bin/"
cat >"$bcm_arm/bin/tom-hw-x86" <<'EOF'
#!/bin/bash
exit 1
EOF
chmod +x "$bcm_arm/bin/tom-hw-pci" "$bcm_arm/bin/tom-pkg-add" "$bcm_arm/bin/tom-hw-x86"
bcm_arm_out=$(env PATH="$bcm_arm/bin:$PROJECT_ROOT/bin:$PATH" TOM_TEST_PCI_LOG="$bcm_arm/pci.log" \
  TOM_TEST_PKG_LOG="$bcm_arm/pkg.log" TOM_TARGET_ROOT="$bcm_arm/target" \
  bash "$hardware/fix-bcm43xx.sh")
assert_contains "$bcm_arm_out" "x86_64-only" "non-x86 Broadcom fallback message"
assert_eq "$(cat "$bcm_arm/pkg.log" 2>/dev/null || true)" "" "non-x86 does not queue x86-only packages"
[[ ! -e $bcm_arm/target/etc/modules-load.d/tom-bcm43xx.conf ]] ||
  fail "non-x86 must not write the wl modules-load config"
pass "fix-bcm43xx.sh auto-selects wl driver and headers on x86_64 only"

# fix-n1x-gpu-memory.sh rewrites the N1x EXPOSED_DISP_FRM reservation and is
# idempotent.
n1x="$TMP/n1x"
mkdir -p "$n1x/bin" "$n1x/proc" "$n1x/sys/bus/acpi/devices/NVDA0200:00" \
  "$n1x/sys/class/dmi/id" "$n1x/image" "$n1x/efivars"
cat >"$n1x/bin/uname" <<'EOF'
#!/bin/bash
if [[ ${1:-} == -m ]]; then printf 'aarch64\n'; exit 0; fi
exec /usr/bin/uname "$@"
EOF
chmod +x "$n1x/bin/uname"
python3 - "$n1x/efivars/EXPOSED_DISP_FRM-4b086294-0740-4f71-a7b5-85a329c7ec5f" <<'PY'
import sys
raw = bytes([0, 0, 0, 0]) + bytes.fromhex("00 FA 00 00") + bytes.fromhex(
    "00 00 00 20 00 00 00 00 00 00 00 00 01 00 00 00"
) + bytes([1])
open(sys.argv[1], "wb").write(raw)
PY
run_n1x() {
  env PATH="$n1x/bin:$PATH" TOM_PROC_ROOT="$n1x/proc" TOM_SYS_ROOT="$n1x/sys" \
    TOM_IMAGE_ROOT="$n1x/image" TOM_EFIVARS="$n1x/efivars" \
    bash "$hardware/fix-n1x-gpu-memory.sh"
}
out=$(run_n1x)
[[ $out == *"Set the N1x GPU memory reservation to 4 GiB"* ]] ||
  fail "fix-n1x-gpu-memory.sh did not report reservation update: $out"
[[ $(od -An -v -tx1 -j4 -N4 "$n1x/efivars/EXPOSED_DISP_FRM-4b086294-0740-4f71-a7b5-85a329c7ec5f" | tr -d ' \n') == "00100000" ]] ||
  fail "fix-n1x-gpu-memory.sh did not write the 4 GiB reservation size"
out=$(run_n1x)
[[ $out == *"already set to 4 GiB"* ]] ||
  fail "fix-n1x-gpu-memory.sh rerun was not idempotent: $out"
pass "fix-n1x-gpu-memory.sh updates the efivar layout idempotently"

# qualcomm/oem-firmware.sh maps missing/Windows-extracted firmware folders to
# board packages found through the package repository seam.
oem="$TMP/oem"
mkdir -p "$oem/bin" "$oem/proc/device-tree" "$oem/sys/firmware/efi" "$oem/target"
printf 'qcom,x1e80100\0' >"$oem/proc/device-tree/compatible"
cat >"$oem/bin/uname" <<'EOF'
#!/bin/bash
if [[ ${1:-} == -m ]]; then printf 'aarch64\n'; exit 0; fi
exec /usr/bin/uname "$@"
EOF
cat >"$oem/bin/qcom-firmware-extract" <<'EOF'
#!/bin/bash
printf '%s\n' 'qcom/x1e80100/microsoft/denali/qcadsp8480.mbn'
EOF
cat >"$oem/bin/pacman" <<'EOF'
#!/bin/bash
case "${1:-}" in
  -T) exit 1 ;;
  -Sp)
    printf '%s\n' "qcom-firmware-x1e80100-microsoft-denali"
    ;;
  *) exit 1 ;;
esac
EOF
cat >"$oem/bin/tom-pkg-add" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$TOM_TEST_PKG_LOG"
EOF
chmod +x "$oem/bin/uname" "$oem/bin/qcom-firmware-extract" "$oem/bin/pacman" "$oem/bin/tom-pkg-add"
env -i PATH="$oem/bin:$PROJECT_ROOT/bin:/usr/bin:/bin" HOME="$oem"   TOM_ROOT="$PROJECT_ROOT" TOM_PROC_ROOT="$oem/proc" TOM_SYS_ROOT="$oem/sys"   TOM_IMAGE_ROOT="$oem/target" TOM_TARGET_ROOT="$oem/target"   TOM_TEST_PKG_LOG="$oem/pkg.log"   bash "$hardware/qualcomm/oem-firmware.sh" >/dev/null ||
  fail "qualcomm/oem-firmware.sh failed in fixture root"
assert_eq "$(cat "$oem/pkg.log")" "qcom-firmware-x1e80100-microsoft-denali"   "oem firmware package selection"
pass "qualcomm/oem-firmware.sh selects board firmware packages from repository metadata"

printf '\nS0 hardware leaf checks passed.\n'
