#!/bin/bash
# S0 (hardware provisioning) — deferred queue, offline consume, failure/retry, apply immediate.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
SAVED_PATH=$PATH
STUB_BIN="$TMP/net-stubs"
NET_LOG="$TMP/net-called.log"
mkdir -p "$STUB_BIN"
for tool in curl wget pacman git ssh; do
  cat >"$STUB_BIN/$tool" <<SH
#!/bin/bash
printf '%s\n' "$tool" >>"$NET_LOG"
exit 99
SH
  chmod +x "$STUB_BIN/$tool"
done

assert_file "$PROJECT_ROOT/bin/tom-apply-hardware"
assert_file "$PROJECT_ROOT/bin/tom-provision-hardware"
assert_file "$PROJECT_ROOT/install/provisioning/tom-provision-hardware.service"

make_world() {
  local root=$1
  mkdir -p "$root/bin" "$root/proc" "$root/sys/bus/pci/devices" "$root/sys/class/power_supply" \
    "$root/sys/bus/acpi/devices" "$root/dev" "$root/run/udev/data" \
    "$root/usr/share/vulkan/icd.d" "$root/usr/share/tom/platform"
  cat >"$root/bin/uname" <<'SH'
#!/bin/bash
[[ ${1:-} == -m ]] && { echo x86_64; exit 0; }
exec /usr/bin/uname "$@"
SH
  cat >"$root/bin/systemd-detect-virt" <<'SH'
#!/bin/bash
exit 1
SH
  cat >"$root/bin/limine-mkinitcpio" <<'SH'
#!/bin/bash
exit 0
SH
  chmod +x "$root/bin/uname" "$root/bin/systemd-detect-virt" "$root/bin/limine-mkinitcpio"
  printf 'MemTotal:        4000000 kB\n' >"$root/proc/meminfo"
}

add_pci() {
  local root=$1 bdf=$2 vendor=$3 device=$4 class=$5
  local dir="$root/sys/bus/pci/devices/$bdf"
  mkdir -p "$dir"
  printf '%s\n' "$vendor" >"$dir/vendor"
  printf '%s\n' "$device" >"$dir/device"
  printf '%s\n' "$class" >"$dir/class"
}

add_intel_gpu() {
  add_pci "$1" 0000:00:02.0 0x8086 0x0166 0x030000
  ln -sfn "../../../../bus/pci/drivers/i915" "$1/sys/bus/pci/devices/0000:00:02.0/driver"
}

write_manifest() {
  local root=$1 platform=$2 profile=${3:-}
  mkdir -p "$root/var/lib/tom/image"
  {
    printf 'format=1\nplatform=%s\n' "$platform"
    [[ -z $profile ]] || printf 'profile=%s\n' "$profile"
  } >"$root/var/lib/tom/image/target"
  chmod 0755 "$root/var/lib/tom/image"
  chmod 0644 "$root/var/lib/tom/image/target"
}

run_tom() {
  local root=$1
  shift
  env -i PATH="$root/bin:$STUB_BIN:$SAVED_PATH" HOME="$root" LC_ALL=C \
    TOM_ROOT="$root" TOM_PROC_ROOT="$root/proc" TOM_SYS_ROOT="$root/sys" \
    TOM_PKG_BACKEND=mock "$@"
}

installed_packages() {
  local root=$1 file="$1/etc/tom/mock-packages.txt"
  if [[ -f $file ]]; then
    sed '/^$/d' "$file" | LC_ALL=C sort
  fi
}

# --- Deferral writes the queue, arms the unit, runs no leaves -----------------
defer_root="$TMP/defer"
make_world "$defer_root"
write_manifest "$defer_root" x86
expected_queue=$(sed -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' "$PROJECT_ROOT/install/hardware/leaves.list" |
  sed 's|^|install/hardware/|')
expected_steps=$(printf '%s\n' "$expected_queue" | wc -l | tr -d ' ')
out=$(run_tom "$defer_root" "$PROJECT_ROOT/bin/tom-apply-hardware" --defer-provisioning)
assert_contains "$out" "Image build for x86 (desktop): deferred $expected_steps hardware steps to first boot" "defer output"
queue="$defer_root/var/lib/tom/image/deferred-steps"
assert_file "$queue"
assert_eq "$(cat "$queue")" "$expected_queue" "deferred queue order"
assert_file "$defer_root/etc/systemd/system/tom-provision-hardware.service"
assert_contains "$(cat "$defer_root/etc/systemd/system/tom-provision-hardware.service")" \
  "ExecStart=/usr/bin/tom provision hardware" "service unit ExecStart"
assert_eq "$(readlink "$defer_root/etc/systemd/system/multi-user.target.wants/tom-provision-hardware.service")" \
  "/etc/systemd/system/tom-provision-hardware.service" "service wants symlink"
assert_eq "$(installed_packages "$defer_root")" "" "deferral runs no package leaves"
[[ ! -e $defer_root/etc/sysctl.d/zz-tom-low-memory.conf ]] || fail "deferral must not run low-memory leaf"
assert_file "$defer_root/var/lib/tom/image/target"
pass "tom-apply-hardware --defer-provisioning queues leaves and arms the service without running them"

# Re-running deferral rewrites the same queue idempotently.
out=$(run_tom "$defer_root" "$PROJECT_ROOT/bin/tom-apply-hardware" --defer-provisioning)
assert_eq "$(sed '/^$/d' "$queue" | wc -l | tr -d ' ')" "$expected_steps" "deferral rerun does not duplicate queue"
assert_eq "$(readlink "$defer_root/etc/systemd/system/multi-user.target.wants/tom-provision-hardware.service")" \
  "/etc/systemd/system/tom-provision-hardware.service" "deferral rerun keeps one wants symlink"
pass "re-running deferral is idempotent"

# Cloud profile defers zero hardware leaves but still arms the service.
cloud_root="$TMP/cloud"
make_world "$cloud_root"
write_manifest "$cloud_root" x86 cloud
out=$(run_tom "$cloud_root" "$PROJECT_ROOT/bin/tom-apply-hardware" --defer-provisioning)
assert_contains "$out" "Image build for x86 (cloud): deferred 0 hardware steps" "cloud defer output"
assert_file "$cloud_root/var/lib/tom/image/deferred-steps"
assert_eq "$(sed '/^$/d' "$cloud_root/var/lib/tom/image/deferred-steps")" "" "cloud queue is empty"
assert_file "$cloud_root/etc/systemd/system/tom-provision-hardware.service"
pass "cloud profile defers an empty hardware queue and still arms first-boot retirement"

# Invalid manifests are rejected without writing a queue or service.
for spec in "bad-format|format=2\nplatform=x86\n" "unknown-platform|format=1\nplatform=riscv\n" \
  "bad-profile|format=1\nplatform=x86\nprofile=bogus\n" "bare-line|format=1\nx86\n"; do
  name=${spec%%|*}
  body=${spec#*|}
  root="$TMP/invalid-$name"
  make_world "$root"
  mkdir -p "$root/var/lib/tom/image"
  chmod 0755 "$root/var/lib/tom/image"
  printf '%b' "$body" >"$root/var/lib/tom/image/target"
  chmod 0644 "$root/var/lib/tom/image/target"
  if out=$(run_tom "$root" "$PROJECT_ROOT/bin/tom-apply-hardware" --defer-provisioning 2>&1); then
    fail "invalid manifest $name must be rejected"
  fi
  [[ ! -e $root/var/lib/tom/image/deferred-steps ]] || fail "invalid manifest $name must not write a queue"
  [[ ! -e $root/etc/systemd/system/tom-provision-hardware.service ]] || fail "invalid manifest $name must not arm the service"
done
untrusted_root="$TMP/untrusted"
make_world "$untrusted_root"
write_manifest "$untrusted_root" x86
chmod 0664 "$untrusted_root/var/lib/tom/image/target"
if out=$(run_tom "$untrusted_root" "$PROJECT_ROOT/bin/tom-apply-hardware" --defer-provisioning 2>&1); then
  fail "group-writable manifest must be rejected"
fi
assert_contains "$out" "root-owned regular file" "untrusted manifest error"
pass "invalid or untrusted image manifests are rejected"

# --- Provision consumes the queue offline and idempotently --------------------
add_intel_gpu "$defer_root"
out=$(run_tom "$defer_root" "$PROJECT_ROOT/bin/tom-provision-hardware")
assert_contains "$out" "First boot of an image built for x86, on x86 hardware" "first boot output"
assert_contains "$out" "Running deferred hardware step install/hardware/vulkan.sh" "runs first queued step"
assert_contains "$out" "Running deferred hardware step install/hardware/intel/video-acceleration.sh" "runs last queued step"
assert_contains "$out" "Deferred hardware setup is complete" "provision complete message"
assert_file "$defer_root/var/lib/tom/image/target.booted"
[[ ! -e $defer_root/var/lib/tom/image/target ]] || fail "provision must retire the manifest"
[[ ! -e $queue ]] || fail "provision must remove the completed queue"
[[ ! -L $defer_root/etc/systemd/system/multi-user.target.wants/tom-provision-hardware.service ]] ||
  fail "provision must disarm the service wants symlink"
assert_eq "$(installed_packages "$defer_root")" "$(printf 'libva-intel-driver\nvulkan-intel')" \
  "provision installed hardware packages"
assert_contains "$(cat "$defer_root/etc/sysctl.d/zz-tom-low-memory.conf")" "vm.swappiness=100" "low-memory leaf ran"
[[ ! -e $NET_LOG ]] || fail "provisioning must not invoke network/package tools: $(cat "$NET_LOG")"
pass "tom-provision-hardware consumes the queue offline, installs packages and retires the manifest"

out=$(run_tom "$defer_root" "$PROJECT_ROOT/bin/tom-provision-hardware")
assert_contains "$out" "No deferred hardware setup pending" "second provision is empty"
assert_eq "$(installed_packages "$defer_root")" "$(printf 'libva-intel-driver\nvulkan-intel')" \
  "second provision keeps packages without duplicates"
pass "tom-provision-hardware is idempotent when nothing is pending"

# Cloud empty queue still retires manifest and disarms cleanly.
out=$(run_tom "$cloud_root" "$PROJECT_ROOT/bin/tom-provision-hardware")
assert_contains "$out" "First boot of an image built for x86" "cloud provision retires manifest"
assert_contains "$out" "Deferred hardware setup is complete" "cloud provision complete"
assert_file "$cloud_root/var/lib/tom/image/target.booted"
[[ ! -e $cloud_root/var/lib/tom/image/deferred-steps ]] || fail "cloud provision removes empty queue"
[[ ! -L $cloud_root/etc/systemd/system/multi-user.target.wants/tom-provision-hardware.service ]] ||
  fail "cloud provision disarms service"
pass "tom-provision-hardware retires a cloud image with an empty queue"

# --- Partial failure stays queued, retry resumes at the failed step -----------
fail_root="$TMP/fail"
make_world "$fail_root"
write_manifest "$fail_root" x86
mkdir -p "$fail_root/sys/bus/pci/devices/0000:02:00.0"
printf '0x10de\n' >"$fail_root/sys/bus/pci/devices/0000:02:00.0/vendor"
printf '0x2684\n' >"$fail_root/sys/bus/pci/devices/0000:02:00.0/device"
printf '0x030000\n' >"$fail_root/sys/bus/pci/devices/0000:02:00.0/class"
run_tom "$fail_root" "$PROJECT_ROOT/bin/tom-apply-hardware" --defer-provisioning >/dev/null
# Block the mock package state directory so nvidia.sh fails after vulkan.sh succeeds.
printf 'blocked\n' >"$fail_root/state-blocker"
out=""
rc=0
out=$(env -i PATH="$fail_root/bin:$STUB_BIN:$SAVED_PATH" HOME="$fail_root" LC_ALL=C \
  TOM_ROOT="$fail_root" TOM_PROC_ROOT="$fail_root/proc" TOM_SYS_ROOT="$fail_root/sys" \
  TOM_PKG_BACKEND=mock TOM_PKG_STATE_FILE="$fail_root/state-blocker/mock-packages.txt" \
  "$PROJECT_ROOT/bin/tom-provision-hardware" 2>&1) || rc=$?
(( rc == 75 )) || fail "partial failure exits 75 (got $rc)" "$out"
assert_contains "$out" "Deferred hardware step failed: install/hardware/nvidia.sh" "failure names failed step"
remaining=$(cat "$fail_root/var/lib/tom/image/deferred-steps")
expected_remaining=$(sed -n '/^nvidia.sh$/,$p' "$PROJECT_ROOT/install/hardware/leaves.list" |
  sed 's|^|install/hardware/|')
assert_eq "$remaining" "$expected_remaining" "failed step and later steps remain queued"
assert_file "$fail_root/var/lib/tom/image/target.booted"
pass "a failed deferred step exits 75 and remains queued with later steps"

# Retry after fixing the package state completes the remaining steps.
rm -f "$fail_root/state-blocker"
mkdir -p "$fail_root/state-fixed"
out=$(env -i PATH="$fail_root/bin:$STUB_BIN:$SAVED_PATH" HOME="$fail_root" LC_ALL=C \
  TOM_ROOT="$fail_root" TOM_PROC_ROOT="$fail_root/proc" TOM_SYS_ROOT="$fail_root/sys" \
  TOM_PKG_BACKEND=mock TOM_STATE_DIR="$fail_root/state-fixed" \
  "$PROJECT_ROOT/bin/tom-provision-hardware")
assert_contains "$out" "Running deferred hardware step install/hardware/nvidia.sh" "retry resumes at failed step"
assert_not_contains "$out" "Running deferred hardware step install/hardware/network.sh" "retry does not rerun completed step"
assert_contains "$out" "Deferred hardware setup is complete" "retry completes"
[[ ! -e $fail_root/var/lib/tom/image/deferred-steps ]] || fail "retry removes queue when complete"
assert_file "$fail_root/state-fixed/mock-packages.txt"
assert_contains "$(cat "$fail_root/state-fixed/mock-packages.txt")" "linux-tom-nvidia-open" "retry installed nvidia packages"
assert_file "$fail_root/etc/modprobe.d/nvidia-tom.conf"
pass "retrying provision-hardware resumes at the failed step and completes"

# --- Malformed / untrusted queue and step validation --------------------------
malformed_root="$TMP/malformed"
make_world "$malformed_root"
mkdir -p "$malformed_root/var/lib/tom/image"
printf 'etc/passwd\n' >"$malformed_root/var/lib/tom/image/deferred-steps"
rc=0
out=$(run_tom "$malformed_root" "$PROJECT_ROOT/bin/tom-provision-hardware" 2>&1) || rc=$?
(( rc == 1 )) || fail "invalid deferred step exits 1 (got $rc)" "$out"
assert_contains "$out" "not a hardware setup step" "invalid step error"

symlink_root="$TMP/symlink"
make_world "$symlink_root"
mkdir -p "$symlink_root/var/lib/tom/image"
ln -s ../outside "$symlink_root/var/lib/tom/image/deferred-steps"
rc=0
out=$(run_tom "$symlink_root" "$PROJECT_ROOT/bin/tom-provision-hardware" 2>&1) || rc=$?
(( rc == 1 )) || fail "dangling queue symlink exits 1 (got $rc)" "$out"
assert_contains "$out" "root-owned regular file" "dangling queue error"

writable_root="$TMP/writable"
make_world "$writable_root"
mkdir -p "$writable_root/var/lib/tom/image"
printf 'install/hardware/vulkan.sh\n' >"$writable_root/var/lib/tom/image/deferred-steps"
chmod 0666 "$writable_root/var/lib/tom/image/deferred-steps"
rc=0
out=$(run_tom "$writable_root" "$PROJECT_ROOT/bin/tom-provision-hardware" 2>&1) || rc=$?
(( rc == 1 )) || fail "world-writable queue exits 1 (got $rc)" "$out"
assert_contains "$out" "root-owned regular file" "untrusted queue error"
pass "provision-hardware rejects malformed and untrusted queues with exit 1"

# --- Apply immediately when not an image build ---------------------------------
immediate_root="$TMP/immediate"
make_world "$immediate_root"
add_intel_gpu "$immediate_root"
out=$(run_tom "$immediate_root" "$PROJECT_ROOT/bin/tom-apply-hardware" --defer-provisioning)
assert_contains "$out" "Not an image build" "apply without manifest runs immediately"
assert_contains "$out" "Hardware setup applied." "apply immediate output"
[[ ! -e $immediate_root/var/lib/tom/image/deferred-steps ]] || fail "immediate apply writes no queue"
[[ ! -e $immediate_root/etc/systemd/system/tom-provision-hardware.service ]] || fail "immediate apply arms no service"
assert_eq "$(installed_packages "$immediate_root")" "$(printf 'libva-intel-driver\nvulkan-intel')" \
  "immediate apply installs packages"
assert_file "$immediate_root/etc/sysctl.d/zz-tom-low-memory.conf"
assert_contains "$(cat "$immediate_root/etc/sysctl.d/zz-tom-low-memory.conf")" "vm.swappiness=100" "immediate apply writes config"
pass "tom-apply-hardware runs hardware leaves immediately when there is no image manifest"

# Non-root without any fixture root refuses to run.
if out=$(env -i PATH="$SAVED_PATH" HOME="$TMP" "$PROJECT_ROOT/bin/tom-apply-hardware" --defer-provisioning 2>&1); then
  fail "non-root apply without fixture root must be refused"
fi
assert_contains "$out" "must run as root" "apply root requirement"
if out=$(env -i PATH="$SAVED_PATH" HOME="$TMP" "$PROJECT_ROOT/bin/tom-provision-hardware" 2>&1); then
  fail "non-root provision without fixture root must be refused"
fi
assert_contains "$out" "must run as root" "provision root requirement"
pass "apply/provision hardware require root or a fixture root"

# No network tool was invoked during any apply/provision test.
[[ ! -e $NET_LOG ]] || fail "provisioning invoked network/package tools: $(cat "$NET_LOG")"
pass "deferred provisioning is offline-safe (no network or package manager calls)"

# --- interrupted runs ------------------------------------------------------------
locked="$TMP/locked"
make_world "$locked"
take_lock() {
  mkdir -p "$locked/var/lib/tom/image/lock.d"
  printf 'install/hardware/no-longer-shipped.sh\n' >"$locked/var/lib/tom/image/deferred-steps"
  [[ -z ${1:-} ]] || echo "$1" >"$locked/var/lib/tom/image/lock.d/owner"
}
boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null) || boot_id=unknown
for owner in "" "$boot_id $$"; do
  take_lock "$owner"
  if out=$(run_tom "$locked" "$PROJECT_ROOT/bin/tom-provision-hardware" 2>&1); then fail "a live run must keep its lock"; fi
  assert_contains "$out" "another tom-provision-hardware run is in progress" "live lock"
  [[ -d $locked/var/lib/tom/image/lock.d ]] || fail "a live lock must stay"
done
sleep 0 &
gone=$!
wait "$gone"
for owner in "another-boot $$" "$boot_id $gone" old; do
  take_lock "$owner"
  if [[ $owner == old ]]; then
    rm "$locked/var/lib/tom/image/lock.d/owner"
    touch -t 202001010000 "$locked/var/lib/tom/image/lock.d"
  fi
  out=$(run_tom "$locked" "$PROJECT_ROOT/bin/tom-provision-hardware" 2>&1) || fail "stale lock: $out"
  assert_contains "$out" "Resuming a hardware setup run that was interrupted" "stale lock ($owner)"
  [[ ! -e $locked/var/lib/tom/image/lock.d ]] || fail "the lock must be released"
done
pass "a run that a restart or a rollback interrupted does not block the next one"

echo
echo "S0 hardware provisioning checks passed."
