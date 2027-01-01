#!/bin/bash
# S0 (macOS-side installer) — host detection, target planning (VM/disk-image/
# USB), cached/fetched/fixture inputs, checksum validation, disk safety
# refusals, handoff commands and safe fixture/stubbed execution. Hermetic:
# PATH-stubbed host tools, temp cache/targets; never touches a real disk or
# the network.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

TOOL="$PROJECT_ROOT/bin/tom-macos-installer"
EXAMPLE_FIXTURE="$PROJECT_ROOT/install/macos/fixture-host.example.json"
for f in bin/tom-macos-installer lib/tom/macos_installer.py \
  install/macos/README.md install/macos/fixture-host.example.json; do
  assert_file "$PROJECT_ROOT/$f"
done
[[ -x $TOOL ]] || fail "tom-macos-installer must be executable"
python3 -m py_compile "$PROJECT_ROOT/lib/tom/macos_installer.py"
assert_contains "$("$TOOL" --help)" "tom-macos-installer" "macos installer help"
pass "macOS installer tool, docs and fixture host example are present"

# Stub host tools log invocations and never touch a real disk/network.
STUB="$TMP/stub"
mkdir -p "$STUB"
LOG="$TMP/tools.log"
cat >"$STUB/_log" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >>"$TOM_STUB_LOG"
SH
chmod +x "$STUB/_log"
cat >"$STUB/curl" <<'SH'
#!/bin/bash
"$(dirname -- "$0")/_log" "curl $*"
out=""
prev=""
for arg in "$@"; do
  if [[ $prev == "-o" ]]; then out=$arg; fi
  prev=$arg
done
if [[ -n ${TOM_CURL_FAIL:-} ]]; then
  echo "curl fixture failure" >&2
  exit 1
fi
if [[ -n ${TOM_CURL_WRONG_BYTES:-} ]]; then
  printf 'wrong-fixture-bytes' >"$out"
else
  printf 'fake-tom-iso-bytes' >"$out"
fi
SH
cat >"$STUB/dd" <<'SH'
#!/bin/bash
"$(dirname -- "$0")/_log" "dd $*"
out=""
in=""
for arg in "$@"; do
  case "$arg" in
    of=*) out=${arg#of=} ;;
    if=*) in=${arg#if=} ;;
  esac
done
if [[ -n ${TOM_DD_FAIL:-} ]]; then
  echo "dd fixture failure" >&2
  exit 1
fi
if [[ -n $out ]]; then cp "$in" "$out"; fi
SH
cat >"$STUB/asr" <<'SH'
#!/bin/bash
"$(dirname -- "$0")/_log" "asr $*"
SH
cat >"$STUB/diskutil" <<'SH'
#!/bin/bash
"$(dirname -- "$0")/_log" "diskutil $*"
echo "diskutil should not be called in fixture host mode" >&2
exit 1
SH
chmod +x "$STUB/curl" "$STUB/dd" "$STUB/asr" "$STUB/diskutil"

stub_env() {
  : >"$LOG"
  env PATH="$STUB:$PATH" TOM_STUB_LOG="$LOG" "$@"
}
tool_log() { [[ -f $LOG ]] && cat "$LOG" || true; }

# Fixture ISO/cache inputs.
CACHE="$TMP/cache"
mkdir -p "$CACHE"
ISO="$TMP/tom-arch-aarch64.iso"
printf 'fake-tom-iso-bytes' >"$ISO"
ISO_SHA=$(shasum -a 256 "$ISO" | awk '{print $1}')
printf '%s  %s\n' "$ISO_SHA" "$(basename "$ISO")" >"$ISO.sha256"

assert_contains "$("$TOOL" --fixture --target vm --plan --json)" '"target": "vm"' "fixture dry-run JSON"
pass "macOS installer prints a deterministic fixture plan"

# --- VM plan: no writes, QEMU offline HVF argv, handoff commands -----------
VM_PLAN="$TMP/vm-plan.json"
stub_env "$TOOL" --fixture --target vm --disk "$TMP/vm-disk.img" --plan --json >"$VM_PLAN"
python3 - "$VM_PLAN" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["format"] == 1 and p["kind"] == "tom-macos-install-plan"
assert p["platform"] == "aarch64-apple"
assert p["host"]["model"] == "Mac16,10" and p["host"]["source"] == "fixture"
assert p["host"]["apple_silicon"] is True and p["host"]["hv_support"] is True
assert p["target"] == "vm" and p["execute"] is False
assert p["input"]["kind"] == "fixture"
assert p["disk"]["path"].endswith("vm-disk.img") and p["disk"]["format"] == "raw"
steps = {s["id"]: s for s in p["steps"]}
assert set(steps) == {"create-vm-disk", "copy-efi-vars", "launch-vm"}
qemu = steps["launch-vm"]["command"]
assert qemu[0] == "qemu-system-aarch64"
assert "-accel" in qemu and "hvf" in qemu and "-nic" in qemu and "none" in qemu
assert "-M" in qemu and "virt" in qemu and "-cpu" in qemu and "host" in qemu
assert p["handoff"]["root_build"][:4] == ["tom-root-build", "--root", p["handoff"]["root_build"][2], "--platform"]
assert "--platform" in p["handoff"]["root_build"] and "aarch64-apple" in p["handoff"]["root_build"]
assert "--boot" in p["handoff"]["root_build"] and "limine" in p["handoff"]["root_build"]
assert "--profile" in p["handoff"]["root_build"] and "recommended" in p["handoff"]["root_build"]
installer = p["handoff"]["installer"]
assert installer[0] == "tom-installer" and "aarch64-apple" in installer and "--encrypt" in installer
assert p["handoff"]["iso_build"] is None
assert any("m1n1" in w and "gap" in w for w in p["warnings"])
print("ok - VM plan metadata, QEMU argv, handoff and warnings validate")
PY
[[ ! -e $TMP/vm-disk.img && ! -e "$TMP/vm-disk.img.vars.fd" ]] || fail "VM plan must not write files"
[[ -z $(tool_log) ]] || fail "VM plan must not run host tools: $(tool_log)"
stub_env "$TOOL" --fixture --target vm --disk "$TMP/vm-disk.img" --plan --json >"$TMP/vm-plan2.json"
assert_eq "$(cat "$VM_PLAN")" "$(cat "$TMP/vm-plan2.json")" "VM plan JSON is deterministic"
pass "VM plan is deterministic, writes nothing and includes offline QEMU argv and handoff"

# Handoff with root+mirror includes iso-build command.
stub_env "$TOOL" --fixture --target vm --disk "$TMP/vm-iso.img" --plan --json \
  --root "$TMP/root" --mirror "$TMP/mirror" >"$TMP/vm-iso.json"
python3 - "$TMP/vm-iso.json" "$TMP/root" "$TMP/mirror" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
iso = p["handoff"]["iso_build"]
assert iso and iso[0] == "tom-iso-build"
assert "--root" in iso and sys.argv[2] in iso and "--mirror" in iso and sys.argv[3] in iso
assert "--platform" in iso and "aarch64-apple" in iso
assert "--fixture" in iso
assert "--iso" in iso and any(x.endswith("tom-arch-aarch64.iso") for x in iso)
assert "--mirror" in p["handoff"]["root_build"] and sys.argv[3] in p["handoff"]["root_build"]
print("ok - root+mirror handoff includes tom-iso-build and passes mirror to root-build")
PY
pass "root+mirror handoff produces tom-iso-build/root-build/installer commands"

# --- Fixture host model selection and fixture-host file ---------------------
stub_env "$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --iso "$ISO" \
  --target vm --disk "$TMP/host-vm.img" --plan --json >"$TMP/host-vm.json"
python3 - "$TMP/host-vm.json" "$ISO_SHA" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["host"]["source"] == "fixture" and p["host"]["model"] == "Mac16,10"
assert p["input"]["kind"] == "iso" and p["input"]["sha256"] == sys.argv[2]
assert p["input"]["size"] == len(b"fake-tom-iso-bytes")
print("ok - fixture host file and explicit ISO checksum are reported")
PY
pass "fixture host file supplies deterministic Apple Silicon host detection"

# Intel/Intel-chip/non-Darwin fixture hosts fail closed.
BAD_INTEL="$TMP/intel-host.json"
python3 - "$EXAMPLE_FIXTURE" "$BAD_INTEL" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
data["host"]["machine"] = "x86_64"
data["host"]["chip"] = "Intel(R) Core(TM) i9"
data["host"]["model"] = "MacBookPro16,1"
data["host"]["apple_silicon"] = False
open(sys.argv[2], "w").write(json.dumps(data))
PY
if out=$("$TOOL" --fixture-host "$BAD_INTEL" --iso "$ISO" --plan --json 2>&1); then
  fail "Intel Mac fixture host must be refused"
fi
assert_contains "$out" "Apple Silicon" "Intel Mac refusal"
BAD_LINUX="$TMP/linux-host.json"
printf '{"host":{"system":"Linux","machine":"arm64","model":"Mac16,10","chip":"Apple M4","os_version":"1","hv_support":false},"disks":[]}\n' >"$BAD_LINUX"
if out=$("$TOOL" --fixture-host "$BAD_LINUX" --iso "$ISO" --plan 2>&1); then
  fail "non-Darwin fixture host must be refused"
fi
assert_contains "$out" "Darwin" "non-Darwin refusal"
if out=$("$TOOL" --fixture --fixture-host "$TMP/missing.json" --plan 2>&1); then
  fail "missing fixture host file must be refused"
fi
assert_contains "$out" "fixture host file" "missing fixture host message"
pass "non-Apple-Silicon and malformed fixture hosts are refused"

# --- Input resolution: cached, explicit sidecar, fetch plan/execute --------
cp "$ISO" "$CACHE/tom-arch-aarch64.iso"
cp "$ISO.sha256" "$CACHE/tom-arch-aarch64.iso.sha256"
stub_env "$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --cache-dir "$CACHE" \
  --target vm --disk "$TMP/cache-vm.img" --plan --json >"$TMP/cached.json"
python3 - "$TMP/cached.json" "$ISO_SHA" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["input"]["kind"] == "cached" and p["input"]["cache_hit"] is True
assert p["input"]["sha256"] == sys.argv[2]
print("ok - cached ISO discovery verifies sidecar checksum")
PY
pass "cached ISO discovery verifies the sidecar checksum"

printf '%s  wrong.iso\n' "$(printf '%064d' 0)" >"$TMP/corrupt.iso.sha256"
cp "$ISO" "$TMP/corrupt.iso"
if out=$("$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --iso "$TMP/corrupt.iso" --plan 2>&1); then
  fail "corrupt ISO sidecar must fail"
fi
assert_contains "$out" "checksum" "corrupt sidecar error"
if out=$("$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --iso "$ISO" --sha256 "$(printf '%064d' 0)" --plan 2>&1); then
  fail "wrong explicit --sha256 must fail"
fi
assert_contains "$out" "checksum" "explicit sha mismatch error"
pass "ISO sidecar and explicit sha256 mismatches fail clearly"

# Fetch plan: no network call, plan includes curl step.
FETCH_SHA=$(printf 'fake-tom-iso-bytes' | shasum -a 256 | awk '{print $1}')
stub_env "$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --cache-dir "$CACHE" \
  --fetch-url "https://example.invalid/tom-arch-aarch64.iso" --sha256 "$FETCH_SHA" \
  --target disk-image --disk "$TMP/fetched.img" --plan --json >"$TMP/fetch-plan.json"
python3 - "$TMP/fetch-plan.json" "$FETCH_SHA" "$CACHE/tom-arch-aarch64.iso" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["input"]["kind"] in ("fetch", "cached")
# The cache has the same fixture ISO from above, so verify the cache-hit path
# and also check a fresh cache below.
assert p["input"]["sha256"] == sys.argv[2]
print("ok - fetch plan resolves existing matching cache entry")
PY
# Corrupt the cache sidecar check by using a different expected digest so the fetch path is planned.
FRESH_CACHE="$TMP/fresh-cache"
mkdir -p "$FRESH_CACHE"
UNIT_SHA=$(printf 'fixture-remote-iso' | shasum -a 256 | awk '{print $1}')
stub_env "$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --cache-dir "$FRESH_CACHE" \
  --fetch-url "https://example.invalid/tom-arch-aarch64.iso" --sha256 "$UNIT_SHA" \
  --target disk-image --disk "$TMP/fetched2.img" --plan --json >"$TMP/fetch2.json"
python3 - "$TMP/fetch2.json" "$UNIT_SHA" "$FRESH_CACHE" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["input"]["kind"] == "fetch" and p["input"]["cache_hit"] is False
assert p["input"]["sha256"] == sys.argv[2]
step = p["steps"][0]
assert step["id"] == "fetch-input" and step["command"][0] == "curl"
assert sys.argv[3] in p["input"]["path"]
print("ok - fetch plan includes curl step without invoking it")
PY
[[ ! -e $FRESH_CACHE/tom-arch-aarch64.iso ]] || fail "fetch plan must not download"
[[ -z $(tool_log) ]] || fail "fetch plan must not run curl: $(tool_log)"
pass "fetch plan shows curl + sha256 verification without network access"

if out=$("$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --fetch-url "file:///etc/passwd" --sha256 "$UNIT_SHA" --plan 2>&1); then
  fail "non-http fetch URL must fail"
fi
assert_contains "$out" "http(s)" "fetch URL scheme error"
if out=$("$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --fetch-url "https://example.invalid/tom.iso" --plan 2>&1); then
  fail "fetch without sha256 must fail"
fi
assert_contains "$out" "together" "fetch sha requirement error"
pass "fetch URL and digest validation fail clearly"

# Stub curl writes 'fake-tom-iso-bytes'; use its digest for execute fetch + dd.
stub_env "$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --cache-dir "$FRESH_CACHE" \
  --fetch-url "https://example.invalid/tom-arch-aarch64.iso" --sha256 "$FETCH_SHA" \
  --target disk-image --disk "$TMP/fetched-exec.img" --execute >"$TMP/fetch-exec.out"
assert_file "$FRESH_CACHE/tom-arch-aarch64.iso"
assert_eq "$(cat "$FRESH_CACHE/tom-arch-aarch64.iso")" "fake-tom-iso-bytes" "downloaded fixture cache content"
assert_eq "$(cat "$TMP/fetched-exec.img")" "fake-tom-iso-bytes" "dd copied fetched image"
assert_contains "$(tool_log)" "curl -fL --retry 3 --retry-delay 2" "fetch execute curl args"
assert_contains "$(tool_log)" "dd if=$FRESH_CACHE/tom-arch-aarch64.iso of=$TMP/fetched-exec.img bs=4m" "disk-image dd args"
pass "execute fetch verifies digest and hands off to dd without touching disks"

# Wrong downloaded bytes fail checksum and remove temp/cache.
WRONG_CACHE="$TMP/wrong-cache"
mkdir -p "$WRONG_CACHE"
if out=$(env PATH="$STUB:$PATH" TOM_STUB_LOG="$LOG" TOM_CURL_WRONG_BYTES=1 \
  "$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --cache-dir "$WRONG_CACHE" \
  --fetch-url "https://example.invalid/tom-arch-aarch64.iso" --sha256 "$FETCH_SHA" \
  --target disk-image --disk "$TMP/wrong.img" --execute 2>&1); then
  fail "bad downloaded bytes must fail checksum"
fi
assert_contains "$out" "checksum mismatch" "downloaded checksum mismatch error"
[[ ! -e $WRONG_CACHE/tom-arch-aarch64.iso && ! -e "$WRONG_CACHE/.tom-arch-aarch64.iso.part" ]] ||
  fail "failed fetch must not leave cache/temp file"
[[ ! -e $TMP/wrong.img ]] || fail "failed fetch must not write target image"
pass "fetch checksum failure cleans partial cache and writes nothing"

# --- Disk-image target: fixture execute safe regular file; real dd stub ----
IMG="$TMP/fixture.img"
stub_env "$TOOL" --fixture --target disk-image --disk "$IMG" --execute >"$TMP/img-exec.out"
assert_eq "$(cat "$IMG")" "TOM-MACOS-INSTALLER-FIXTURE-IMAGE" "fixture disk-image content"
if out=$("$TOOL" --fixture --target disk-image --disk "$IMG" --execute 2>&1); then
  fail "existing disk-image target must be refused without --force"
fi
assert_contains "$out" "--force" "existing target refusal"
"$TOOL" --fixture --target disk-image --disk "$IMG" --execute --force >/dev/null ||
  fail "disk-image --force overwrites regular file"
if out=$("$TOOL" --fixture --target disk-image --execute 2>&1); then
  fail "execute without explicit --disk must fail"
fi
assert_contains "$out" "explicit --disk" "execute explicit disk requirement"
pass "fixture disk-image execution writes only a regular temp file and refuses overwrite/ambiguous execute"

if out=$("$TOOL" --fixture --target disk-image --disk /dev/disk9 --plan 2>&1); then
  fail "disk-image target must refuse /dev path"
fi
assert_contains "$out" "use --target usb" "device path for disk-image error"
if out=$("$TOOL" --fixture --target disk-image --disk relative.img --plan 2>&1); then
  fail "relative disk path must fail"
fi
assert_contains "$out" "absolute path" "relative path error"
ln -s "$TMP/fixture.img" "$TMP/link.img"
if out=$("$TOOL" --fixture --target disk-image --disk "$TMP/link.img" --plan 2>&1); then
  fail "symlinked disk path must fail"
fi
assert_contains "$out" "symlinked" "symlink path error"
# Default plan paths are allowed without --disk; execute still requires it.
"$TOOL" --fixture --target disk-image --cache-dir "$TMP/default-cache" --plan --json >/dev/null ||
  fail "plan with default cache path must work"
if out=$("$TOOL" --fixture --target disk-image --cache-dir "$TMP/default-cache" --execute 2>&1); then
  fail "execute with default path only must fail"
fi
assert_contains "$out" "explicit --disk" "default-path execute refusal"
if out=$("$TOOL" --fixture --target disk-image --disk "$TMP/missing-parent/out.img" --plan 2>&1); then
  fail "explicit disk path with missing parent dir must fail"
fi
assert_contains "$out" "parent directory" "missing parent error"
pass "disk-image path safety refuses devices, relative, symlinks and missing parents"

# Real ISO with dd stub plan/execute logs command without touching anything real.
REAL_IMG="$TMP/real-disk.img"
stub_env "$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --iso "$ISO" \
  --target disk-image --disk "$REAL_IMG" --plan --json >"$TMP/real-plan.json"
python3 - "$TMP/real-plan.json" "$ISO" "$REAL_IMG" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
cmd = p["steps"][0]["command"]
assert cmd[0] == "dd" and f"if={sys.argv[2]}" in cmd and f"of={sys.argv[3]}" in cmd and "bs=4m" in cmd
assert p["input"]["kind"] == "iso" and p["input"]["sha256"]
print("ok - disk-image plan uses dd from checked ISO")
PY
[[ ! -e $REAL_IMG && -z $(tool_log) ]] || fail "disk-image plan must not invoke dd"
stub_env "$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --iso "$ISO" \
  --target disk-image --disk "$REAL_IMG" --execute >/dev/null
assert_eq "$(cat "$REAL_IMG")" "fake-tom-iso-bytes" "stub dd created image"
assert_contains "$(tool_log)" "dd if=$ISO of=$REAL_IMG bs=4m" "stub dd invocation"
pass "disk-image execute invokes dd only after explicit --execute --disk"

# --- USB target: safety validation, plan commands, execute refusals --------
USB_PLAN="$TMP/usb-plan.json"
stub_env "$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --iso "$ISO" \
  --target usb --disk /dev/disk9 --plan --json >"$USB_PLAN"
python3 - "$USB_PLAN" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert p["target"] == "usb" and p["execute"] is False
d = p["disk"]
assert d["device"] == "/dev/disk9" and d["raw_device"] == "/dev/rdisk9"
assert d["whole_disk"] is True and d["internal"] is False and d["external"] is True
assert "whole-disk" in d["checks"] and "external" in d["checks"] and "not-system-disk" in d["checks"]
steps = {s["id"]: s for s in p["steps"]}
assert steps["unmount-disk"]["command"] == ["diskutil", "unmountDisk", "force", "/dev/disk9"]
assert steps["write-usb"]["command"] == ["dd", f"if={p['input']['path']}", "of=/dev/rdisk9", "bs=4m"]
assert any("erases" in w for w in p["warnings"])
assert any("root" in w for w in p["warnings"])
print("ok - USB plan validates external disk and shows unmount+dd")
PY
[[ -z $(tool_log) ]] || fail "USB plan must not run diskutil/dd/asr: $(tool_log)"
pass "USB plan validates external whole disk and runs no host tools"

stub_env "$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --iso "$ISO" \
  --target usb --disk /dev/disk9 --method asr --plan --json >"$TMP/usb-asr.json"
python3 - "$TMP/usb-asr.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
cmd = {s["id"]: s for s in p["steps"]}["write-usb"]["command"]
assert cmd[0] == "asr" and "restore" in cmd and "--source" in cmd and "--target" in cmd
assert "--erase" in cmd and "--noverify" in cmd and "--noprompt" in cmd
assert "/dev/disk9" in cmd
assert p["method"] == "asr"
print("ok - USB asr plan command uses restore with erase")
PY
[[ -z $(tool_log) ]] || fail "USB asr plan must not run asr"
pass "USB asr plan builds asr restore command without executing"

# Safety refusals: system/internal disk, partition, non-device, unknown fixture disk, missing disk.
for bad in /dev/disk0 /dev/disk9s1 /dev/sda /dev/disk8; do
  if out=$("$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --iso "$ISO" \
    --target usb --disk "$bad" --plan 2>&1); then
    fail "unsafe USB disk must be refused: $bad"
  fi
done
if out=$("$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --iso "$ISO" --target usb --plan 2>&1); then
  fail "USB target without --disk must fail"
fi
assert_contains "$out" "--disk /dev/diskN" "USB missing disk error"
if out=$("$TOOL" --fixture --target usb --disk /dev/disk9 --plan 2>&1); then
  fail "fixture input must not be allowed for USB target"
fi
assert_contains "$out" "fixture input" "fixture USB refusal"
pass "USB validation refuses system/internal/partition/unknown disks and fixture input"

# Unprivileged execute against USB is refused before any tool runs.
if (( EUID != 0 )); then
  if out=$(stub_env "$TOOL" --fixture-host "$EXAMPLE_FIXTURE" --iso "$ISO" \
    --target usb --disk /dev/disk9 --execute 2>&1); then
    fail "unprivileged USB --execute must be refused"
  fi
  assert_contains "$out" "requires root" "unprivileged USB execute refusal"
  [[ -z $(tool_log) ]] || fail "refused USB execute must not run diskutil/dd/asr: $(tool_log)"
  pass "unprivileged USB execute is refused before any disk tool runs"
else
  skip "unprivileged USB execute refusal" "running as root"
fi

# --- VM execute: prepare sparse disk + firmware vars in temp -----------------
FW="$TMP/firmware"
mkdir -p "$FW"
printf 'code-firmware\n' >"$FW/edk2-aarch64-code.fd"
printf 'vars-firmware\n' >"$FW/edk2-aarch64-vars.fd"
VM_EXEC="$TMP/vm-exec.img"
stub_env "$TOOL" --fixture --target vm --disk "$VM_EXEC" --firmware-dir "$FW" \
  --vm-size-gb 1 --execute >"$TMP/vm-exec.out" 2>"$TMP/vm-exec.err"
[[ -f $VM_EXEC ]] || fail "VM execute must create the sparse disk"
size=$(python3 -c 'import os,sys; print(os.stat(sys.argv[1]).st_size)' "$VM_EXEC")
assert_eq "$size" "1073741824" "VM sparse disk requested size"
assert_file "$VM_EXEC.vars.fd"
assert_eq "$(cat "$VM_EXEC.vars.fd")" "vars-firmware" "VM firmware vars copy"
python3 - "$VM_EXEC" <<'PYVM'
import sys
with open(sys.argv[1], "rb") as handle:
    assert handle.read(1) == b"\0"
print("ok - VM sparse disk is zero-filled until the installer writes")
PYVM
assert_contains "$(cat "$TMP/vm-exec.err")" "pass --launch" "VM execute does not launch QEMU without --launch"
pass "VM execute creates sparse disk and writable EDK2 vars only in temp"

# Plan succeeds with warning; execute fails when firmware missing.
"$TOOL" --fixture --target vm --disk "$TMP/vm-fw-missing.img" --firmware-dir "$TMP/no-fw" --plan --json >"$TMP/vm-fw-missing.json"
python3 - "$TMP/vm-fw-missing.json" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
assert any("EDK2" in w for w in p["warnings"])
print("ok - missing EDK2 firmware is a plan warning")
PY
if out=$("$TOOL" --fixture --target vm --disk "$TMP/vm-fw-missing.img" --firmware-dir "$TMP/no-fw" --execute 2>&1); then
  fail "VM execute without EDK2 firmware must fail"
fi
assert_contains "$out" "firmware" "missing firmware execute error"
pass "VM plan warns about missing firmware and execute refuses"

# Execute requires explicit --disk also for VM (default plan path not enough).
if out=$("$TOOL" --fixture --target vm --cache-dir "$TMP/vm-cache" --firmware-dir "$FW" --execute 2>&1); then
  fail "VM execute without --disk must fail"
fi
assert_contains "$out" "explicit --disk" "VM execute explicit disk error"
pass "execute always requires explicit --disk confirmation"

# Invalid option combinations fail clearly.
if out=$("$TOOL" --fixture --iso "$ISO" --plan 2>&1); then
  fail "--fixture with --iso must fail"
fi
assert_contains "$out" "--fixture" "fixture/iso conflict"
if out=$("$TOOL" --fixture --plan --execute 2>&1); then
  fail "--plan and --execute must be mutually exclusive"
fi
pass "conflicting plan/input options fail cleanly"

echo
echo "S0 macOS installer checks passed."
