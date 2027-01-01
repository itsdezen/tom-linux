#!/bin/bash
# S1 (preview) — boot the interactive Tom Preview through `tom-testbed play --headless`,
# drive the wizard via QMP, capture screenshots and verify the installed root boots.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

RUNNER="$PROJECT_ROOT/testbed/bin/tom-testbed"
ISO="${TOM_TESTBED_CACHE:-$PROJECT_ROOT/testbed/cache}/tom-preview-aarch64.iso"
RUNS="${TOM_TESTBED_RUNS:-$PROJECT_ROOT/testbed/runs}"

if [[ ! -f $ISO ]]; then
  fail "preview ISO missing: $ISO (run: testbed/bin/tom-build-preview)"
fi
if [[ ! -f "$ISO.sha256" ]]; then
  fail "preview ISO checksum sidecar missing: $ISO.sha256 (run: testbed/bin/tom-build-preview)"
fi

before=$(find "$RUNS" -maxdepth 1 -mindepth 1 -type d -name 'play-*' 2>/dev/null | LC_ALL=C sort || true)
mkdir -p "$RUNS"

play_log=$(mktemp)
trap 'rm -f "$play_log"' EXIT
play_pid=""
cleanup() {
  if [[ -n $play_pid ]] && kill -0 "$play_pid" 2>/dev/null; then
    kill -TERM "$play_pid" 2>/dev/null || true
    wait "$play_pid" 2>/dev/null || true
  fi
}
trap 'cleanup; rm -f "$play_log"' EXIT

echo "starting play --headless on $ISO"
"$RUNNER" play --headless --timeout 180 >"$play_log" 2>&1 &
play_pid=$!

run_dir=""
for _ in $(seq 1 100); do
  for d in "$RUNS"/play-*; do
    [[ -d $d ]] || continue
    if ! grep -qxF "$d" <<<"$before"; then
      run_dir=$d
      break
    fi
  done
  [[ -n $run_dir ]] && break
  if ! kill -0 "$play_pid" 2>/dev/null; then
    cat "$play_log" >&2 || true
    fail "play exited before creating a run directory"
  fi
  sleep 0.1
done
[[ -n $run_dir ]] || {
  cat "$play_log" >&2 || true
  fail "play did not create a run directory"
}
echo "run directory: $run_dir"

if ! python3 "$PROJECT_ROOT/testbed/lib/preview-driver.py" \
  "$run_dir" "$run_dir/serial.log" "$run_dir/qmp.sock"; then
  kill -TERM "$play_pid" 2>/dev/null || true
  wait "$play_pid" 2>/dev/null || true
  play_pid=""
  echo "--- serial tail ---" >&2
  tail -60 "$run_dir/serial.log" >&2 || true
  fail "preview QMP driver failed"
fi

wait "$play_pid"
play_pid=""

serial=$(cat "$run_dir/serial.log")
for marker in \
  "TOM_PREVIEW: screen=splash mode=live" \
  "TOM_PREVIEW: splash ready" \
  "TOM_PREVIEW: screen=language" \
  "TOM_PREVIEW: screen=keyboard" \
  "TOM_PREVIEW: screen=timezone" \
  "TOM_PREVIEW: screen=network" \
  "TOM_PREVIEW: screen=disk" \
  "TOM_PREVIEW: screen=account" \
  "TOM_PREVIEW: screen=encryption" \
  "TOM_PREVIEW: screen=progress" \
  "TOM_PREVIEW: install complete" \
  "TOM_PREVIEW: screen=complete" \
  "TOM_PREVIEW: reboot requested" \
  "TOM_PREVIEW: init mode=installed" \
  "TOM_PREVIEW: screen=installed user=tom" \
  "TOM_PREVIEW: installed console shell ready on ttyAMA0" \
  "tom-preview:~#"; do
  assert_contains "$serial" "$marker" "preview serial marker"
done

assert_file "$run_dir/qemu.args"
args=$(cat "$run_dir/qemu.args")
assert_contains "$args" "-nic none" "preview VM offline"
assert_contains "$args" "-device virtio-gpu-pci" "preview graphical framebuffer device"
assert_contains "$args" "readonly=on" "preview ISO read-only"

disk_kb=$(du -k "$run_dir/disk0.qcow2" | awk '{print $1}')
if ((disk_kb < 1024)); then
  fail "installed disk overlay is too small (${disk_kb} KiB); install may not have written the preview root"
fi
pass "installed preview root written to sparse disk (${disk_kb} KiB allocated)"

screens="$run_dir/screens"
for shot in 01-splash 02-language 03-keyboard 04-timezone 05-network 06-disk \
  07-account 08-encryption 09-progress 10-complete 11-installed; do
  assert_file "$screens/$shot.png"
  bytes=$(stat -f%z "$screens/$shot.png" 2>/dev/null || stat -c%s "$screens/$shot.png")
  if ((bytes < 1000)); then
    fail "screenshot too small/blank: $shot.png (${bytes} bytes)"
  fi
done
pass "11 QMP PNG screenshots captured under $screens"

if ps -ax -o command= | grep -F "$run_dir" | grep -v grep >/dev/null 2>&1; then
  fail "preview test left a stray QEMU process"
fi
pass "play/VM stopped cleanly with no stray process"

echo
echo "Preview boot/installer/install checks passed (logs: $run_dir)."
