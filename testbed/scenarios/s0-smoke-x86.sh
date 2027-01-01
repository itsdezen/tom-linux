#!/bin/bash
# S0 (x86_64 TCG smoke lane) — exercise fetch-smoke-x86/smoke-x86 command
# wiring, hermetic SKIP and checksum-validation behavior without network, and
# when the pinned cached Alpine x86_64 ISO and qemu-system-x86_64 exist, a real
# offline QEMU TCG boot to the login prompt. Temp cache/runs only; no network.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

RUNNER="$PROJECT_ROOT/testbed/bin/tom-testbed"
REAL_CACHE=${TOM_TESTBED_CACHE:-$PROJECT_ROOT/testbed/cache}
REAL_QEMU=${TOM_QEMU_X86_64:-$(command -v qemu-system-x86_64 || true)}
X86_ISO_NAME=alpine-virt-3.25.1-x86_64.iso
X86_SHA256=898a1dbca84095f8d154feb34c190d2e7d0c158057bf4013b41b666212d57352

mkdir -p "$TMP/fake-cache" "$TMP/empty-cache" "$TMP/runs"
printf '#!/bin/sh\nexit 0\n' >"$TMP/tool-stub"
chmod +x "$TMP/tool-stub"

# --- command surface and pinned constants ------------------------------------
out=$("$RUNNER" help)
assert_contains "$out" "fetch-smoke-x86" "tom-testbed help"
assert_contains "$out" "smoke-x86" "tom-testbed help"
out=$("$RUNNER" list)
assert_contains "$out" "fetch-smoke-x86" "tom-testbed list"
assert_contains "$out" "smoke-x86" "tom-testbed list"
grep -qF "SMOKE_X86_ISO_SHA256=\"$X86_SHA256\"" "$RUNNER" ||
  fail "tom-testbed x86_64 smoke SHA-256 pin is missing or changed"
grep -qF "SMOKE_X86_ISO_URL=\"https://dl-cdn.alpinelinux.org/alpine/v3.25/releases/x86_64/\$SMOKE_X86_ISO_NAME\"" "$RUNNER" ||
  fail "tom-testbed x86_64 smoke URL pin is missing or changed"
pass "x86_64 TCG smoke commands and pinned ISO metadata are present"

# --- invalid timeout/fetch bounds fail before any network or VM work ---------
if out=$(TOM_SMOKE_X86_TIMEOUT=abc "$RUNNER" smoke-x86 2>&1); then
  fail "smoke-x86 must reject a non-numeric timeout"
fi
assert_contains "$out" "TOM_SMOKE_X86_TIMEOUT must be a positive whole number" "smoke-x86 timeout validation"
if out=$(TOM_SMOKE_X86_FETCH_TIMEOUT=0 TOM_TESTBED_CACHE="$TMP/empty-cache" "$RUNNER" fetch-smoke-x86 2>&1); then
  fail "fetch-smoke-x86 must reject a zero fetch bound"
fi
assert_contains "$out" "TOM_SMOKE_X86_FETCH_TIMEOUT must be a positive whole number" "fetch-smoke-x86 bound validation"
pass "x86_64 TCG smoke lane rejects invalid timeout/fetch bounds"

# --- clear SKIP without cache or qemu tool -----------------------------------
out=$(TOM_TESTBED_CACHE="$TMP/empty-cache" TOM_TESTBED_RUNS="$TMP/runs" \
  TOM_QEMU_X86_64="$TMP/tool-stub" "$RUNNER" smoke-x86 2>&1)
assert_contains "$out" "SKIP: x86_64 TCG smoke skipped" "smoke-x86 missing cache"
assert_contains "$out" "not cached" "smoke-x86 missing cache"
out=$(TOM_TESTBED_CACHE="$TMP/empty-cache" TOM_TESTBED_RUNS="$TMP/runs" \
  TOM_QEMU_X86_64="$TMP/no-such-qemu" "$RUNNER" smoke-x86 2>&1)
assert_contains "$out" "SKIP: x86_64 TCG smoke skipped" "smoke-x86 missing tool"
assert_contains "$out" "qemu-system-x86_64 not found" "smoke-x86 missing tool"
pass "smoke-x86 skips cleanly without cached ISO or qemu-system-x86_64"

# --- cache sidecar and checksum validation -----------------------------------
printf 'not a real iso\n' >"$TMP/fake-cache/$X86_ISO_NAME"
printf '%s  %s\n' "$X86_SHA256" "$X86_ISO_NAME" >"$TMP/fake-cache/$X86_ISO_NAME.sha256"
rc=0
out=$(TOM_TESTBED_CACHE="$TMP/fake-cache" TOM_TESTBED_RUNS="$TMP/runs" \
  TOM_QEMU_X86_64="$TMP/tool-stub" "$RUNNER" smoke-x86 2>&1) || rc=$?
[[ $rc -ne 0 ]] || fail "smoke-x86 must reject a corrupted cached ISO"
assert_contains "$out" "smoke-x86 checksum mismatch" "smoke-x86 corrupted ISO"
printf '%064d  %s\n' 0 "$X86_ISO_NAME" >"$TMP/fake-cache/$X86_ISO_NAME.sha256"
rc=0
out=$(TOM_TESTBED_CACHE="$TMP/fake-cache" TOM_TESTBED_RUNS="$TMP/runs" \
  TOM_QEMU_X86_64="$TMP/tool-stub" "$RUNNER" smoke-x86 2>&1) || rc=$?
[[ $rc -ne 0 ]] || fail "smoke-x86 must reject a wrong sidecar checksum"
assert_contains "$out" "smoke-x86 sidecar checksum mismatch" "smoke-x86 wrong sidecar"
rm -f "$TMP/fake-cache/$X86_ISO_NAME.sha256"
rc=0
out=$(TOM_TESTBED_CACHE="$TMP/fake-cache" TOM_TESTBED_RUNS="$TMP/runs" \
  TOM_QEMU_X86_64="$TMP/tool-stub" "$RUNNER" smoke-x86 2>&1) || rc=$?
[[ $rc -ne 0 ]] || fail "smoke-x86 must reject a missing sidecar"
assert_contains "$out" "smoke-x86 sidecar missing" "smoke-x86 missing sidecar"
pass "smoke-x86 validates cached ISO and sidecar checksums"

# --- real offline TCG boot when the pinned cache and tool are present --------
REAL_ISO="$REAL_CACHE/$X86_ISO_NAME"
if [[ -n $REAL_QEMU && -x $REAL_QEMU && -f $REAL_ISO && -f "$REAL_ISO.sha256" ]]; then
  out=$(TOM_TESTBED_CACHE="$REAL_CACHE" TOM_TESTBED_RUNS="$TMP/real-runs" \
    TOM_QEMU_X86_64="$REAL_QEMU" TOM_SMOKE_X86_TIMEOUT=120 \
    "$RUNNER" smoke-x86 2>&1) || fail "smoke-x86 failed: $out"
  assert_contains "$out" "ok - x86_64 TCG smoke VM booted offline" "smoke-x86 boot"
  run_dir=$(find "$TMP/real-runs" -maxdepth 1 -mindepth 1 -type d -name 'smoke-x86-*' | sed -n '1p')
  [[ -n $run_dir && -d $run_dir ]] || fail "smoke-x86 did not create a run directory"
  [[ -f $run_dir/serial.log ]] || fail "smoke-x86 did not write serial.log"
  assert_contains "$(cat "$run_dir/serial.log")" "localhost login:" "x86_64 TCG serial login"
  assert_contains "$(cat "$run_dir/result.txt")" "status=ok" "x86_64 TCG result file"
  args=$(cat "$run_dir/qemu.args")
  assert_contains "$args" "-accel tcg,thread=multi" "x86_64 TCG accelerator"
  assert_contains "$args" "-nic none" "x86_64 TCG offline network"
  assert_contains "$args" "-display none" "x86_64 TCG headless display"
  assert_contains "$args" "-serial file:" "x86_64 TCG serial log"
  assert_contains "$args" "readonly=on" "x86_64 TCG read-only ISO"
  if ps -ax -o command= | grep -F "$run_dir" | grep -v grep >/dev/null 2>&1; then
    fail "smoke-x86 left a stray QEMU process"
  fi
  pass "real x86_64 TCG smoke boots offline to login and tears down cleanly"
else
  skip "real x86_64 TCG smoke boots offline to login and tears down cleanly" \
    "pinned cached x86_64 ISO or qemu-system-x86_64 not available"
fi

echo
echo "x86_64 TCG smoke lane checks passed."
