#!/bin/bash
# S0 (play) — interactive play argument/ISO resolution and clean headless teardown.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

RUNNER="$PROJECT_ROOT/testbed/bin/tom-testbed"
export TOM_TESTBED_CACHE="$TMP/cache"
export TOM_TESTBED_RUNS="$TMP/runs"
mkdir -p "$TOM_TESTBED_CACHE" "$TOM_TESTBED_RUNS"

out=$("$RUNNER" play --help)
assert_contains "$out" "Usage: tom-testbed play" "play help usage"
assert_contains "$out" "--vnc" "play help mentions vnc"
assert_contains "$out" "--headless" "play help mentions headless"

if out=$("$RUNNER" play 2>&1); then
  fail "play without ISO should fail with clear error"
fi
assert_contains "$out" "no Tom preview/release ISO found" "play missing ISO error"

if out=$("$RUNNER" play "$TMP/missing.iso" 2>&1); then
  fail "play with missing explicit ISO should fail"
fi
assert_contains "$out" "ISO not found" "play missing explicit ISO error"
assert_cmd_fails "play rejects unknown option" "$RUNNER" play --bogus

# A cached default ISO must be checksum-pinned via a sidecar.
printf 'not a real iso\n' >"$TMP/unpinned.iso"
cp "$TMP/unpinned.iso" "$TOM_TESTBED_CACHE/tom-preview-unpinned.iso"
if out=$("$RUNNER" play --headless --timeout 1 2>&1); then
  fail "unpinned cached ISO should be rejected"
fi
assert_contains "$out" "no checksum sidecar" "unpinned cached ISO error"
rm -f "$TOM_TESTBED_CACHE/tom-preview-unpinned.iso"

# A cached ISO with a wrong sidecar checksum is rejected.
cp "$TMP/unpinned.iso" "$TOM_TESTBED_CACHE/tom-preview-bad.iso"
printf '%064d  tom-preview-bad.iso\n' 0 >"$TOM_TESTBED_CACHE/tom-preview-bad.iso.sha256"
if out=$("$RUNNER" play --headless --timeout 1 2>&1); then
  fail "wrong sidecar checksum should be rejected"
fi
assert_contains "$out" "checksum mismatch" "bad sidecar checksum error"
rm -f "$TOM_TESTBED_CACHE/tom-preview-bad.iso" "$TOM_TESTBED_CACHE/tom-preview-bad.iso.sha256"

# Pinned cached ISO selection and clean headless teardown (needs QEMU/firmware).
VARS_NAME='edk2-aarch64-vars.fd'
play_tools_ok=0
if [[ $(uname -s) == Darwin ]]; then
  if [[ -x /opt/homebrew/bin/qemu-system-aarch64 ||
    -n $(command -v qemu-system-aarch64 || true) ]] &&
    [[ -f /opt/homebrew/share/qemu/edk2-aarch64-code.fd ]]; then
    play_tools_ok=1
  fi
elif [[ $(uname -m) == x86_64 || $(uname -m) == amd64 ]]; then
  VARS_NAME='edk2-x86_64-vars.fd'
  edk2=${TOM_EDK2_DIR:-}
  if [[ -z $edk2 || ! -d $edk2 ]]; then
    edk2=/usr/share/edk2
  fi
  if [[ -n $(command -v qemu-system-x86_64 || true) &&
    -f $edk2/x64/OVMF_CODE.4m.fd && -f $edk2/x64/OVMF_VARS.4m.fd ]]; then
    play_tools_ok=1
  fi
fi
if ((!play_tools_ok)); then
  skip "play headless teardown" "QEMU/firmware not available"
  echo
  echo "Play checks passed."
  exit 0
fi

printf 'dummy iso payload\n' >"$TOM_TESTBED_CACHE/tom-preview-test.iso"
(cd "$TOM_TESTBED_CACHE" && shasum -a 256 tom-preview-test.iso >tom-preview-test.iso.sha256)

out=$("$RUNNER" play --headless --timeout 2)
assert_contains "$out" "Tom interactive trial VM" "play starts VM"
assert_contains "$out" "$TOM_TESTBED_CACHE/tom-preview-test.iso" "play selects latest cached Tom preview ISO"
assert_contains "$out" "offline (-nic none)" "play is offline"

run_dir=$(find "$TOM_TESTBED_RUNS" -maxdepth 1 -mindepth 1 -type d -name 'play-*' | sed -n '1p')
[[ -n $run_dir && -d $run_dir ]] || fail "play did not create run directory"
assert_file "$run_dir/disk0.qcow2"
assert_file "$run_dir/$VARS_NAME"
assert_file "$run_dir/qemu.args"
assert_file "$run_dir/serial.log"
assert_file "$run_dir/qemu.err"
assert_file "$run_dir/timed-out"

args=$(cat "$run_dir/qemu.args")
assert_contains "$args" "-display none" "headless display flag"
assert_contains "$args" "-nic none" "offline network flag"
assert_contains "$args" "unix:$run_dir/qmp.sock" "QMP socket captured"
assert_contains "$args" "readonly=on" "base ISO attached read-only"
assert_contains "$args" "bootindex=0" "disk boot entry present"
assert_contains "$args" "bootindex=1" "cdrom boot fallback present"
assert_contains "$args" "-device virtio-gpu-pci" "virtio-gpu framebuffer device"

if ps -ax -o command= | grep -F "$run_dir" | grep -v grep >/dev/null 2>&1; then
  fail "play left a stray QEMU process"
fi
pass "play cleanly stops QEMU with no stray process"

echo
echo "Play checks passed."
