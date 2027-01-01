#!/bin/bash
# S0 (boot rebuild) — initramfs/UKI rebuild command, hooks, backends, and
# deferred/immediate hardware integration. Tools are fixtures; no real
# mkinitcpio/limine/ukify runs.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

assert_file "$PROJECT_ROOT/bin/tom-boot-rebuild"
assert_file "$PROJECT_ROOT/lib/tom/boot.sh"

boot_root="$TMP/root"
mkdir -p "$boot_root/etc/mkinitcpio.conf.d" "$boot_root/etc/boot/hooks/pre.d" \
  "$boot_root/etc/kernel" "$boot_root/usr/lib/modules/6.12-tom" "$boot_root/boot"
printf 'MODULES+=(nvidia)\n' >"$boot_root/etc/mkinitcpio.conf.d/nvidia.conf"
printf 'linux-tom\n' >"$boot_root/usr/lib/modules/6.12-tom/pkgbase"
printf 'vmlinuz\n' >"$boot_root/usr/lib/modules/6.12-tom/vmlinuz"
printf '[UKI]\n' >"$boot_root/etc/kernel/uki.conf"
printf 'root=/dev/vda2 rw\n' >"$boot_root/etc/kernel/cmdline"

tool_log="$TMP/tool.log"
make_tool() {
  local path=$1 name=$2
  cat >"$path" <<SH
#!/bin/bash
printf '%s %s TERM=%s\n' "$name" "\$*" "\$TERM" >>"$tool_log"
if [[ -e "$TMP/fail-$name" ]]; then
  echo "$name failed" >&2
  exit 1
fi
if [[ -e "$TMP/$name-log-fail" ]]; then
  echo "mkinitcpio failed for kernel linux-tom"
  exit 0
fi
SH
  chmod +x "$path"
}
make_tool "$TMP/limine-mkinitcpio" "limine-mkinitcpio"
make_tool "$TMP/mkinitcpio" "mkinitcpio"
cat >"$TMP/ukify" <<SH
#!/bin/bash
printf 'ukify %s TERM=%s\n' "\$*" "\$TERM" >>"$tool_log"
if [[ -e "$TMP/fail-ukify" ]]; then
  echo "ukify failed" >&2
  exit 1
fi
SH
chmod +x "$TMP/ukify"

run_boot() {
  local backend=$1
  shift
  env -i PATH="/usr/bin:/bin" HOME="$TMP/home" LC_ALL=C \
    TOM_IMAGE_ROOT="$boot_root" TOM_BOOT_BACKEND="$backend" \
    TOM_LIMINE_MKINITCPIO="$TMP/limine-mkinitcpio" \
    TOM_MKINITCPIO="$TMP/mkinitcpio" TOM_UKIFY="$TMP/ukify" \
    "$PROJECT_ROOT/bin/tom-boot-rebuild" "$@"
}

# --- dry-run resolves backend and checksum without running a tool ------------
out=$(run_boot limine --dry-run)
assert_contains "$out" "backend: limine" "dry-run backend"
assert_contains "$out" "initramfs inputs:" "dry-run inputs checksum"
assert_contains "$out" "would rebuild: yes (limine-mkinitcpio)" "dry-run plan"
[[ ! -e $tool_log ]] || fail "dry-run must not run boot tools"
pass "tom-boot-rebuild --dry-run reports backend and checksum without running tools"

# --- limine backend and pre-hooks --------------------------------------------
hook_log="$TMP/hooks.log"
cat >"$boot_root/etc/boot/hooks/pre.d/10-refresh.sh" <<SH
#!/bin/bash
printf '%s %s\n' "\$HOOK_CALLER" "\$*" >>"$hook_log"
SH
chmod +x "$boot_root/etc/boot/hooks/pre.d/10-refresh.sh"
out=$(run_boot limine)
assert_contains "$out" "Rebuilding boot images (backend: limine)" "limine rebuild output"
assert_contains "$out" "Boot images rebuilt." "limine rebuild completion"
assert_contains "$(cat "$tool_log")" "limine-mkinitcpio " "limine tool invoked"
assert_contains "$(cat "$hook_log")" "tom-boot-rebuild " "pre-hook invoked with caller"
pass "limine backend runs boot pre-hooks and limine-mkinitcpio"

# kmscon exports TERM=kmscon; boot tools still get linux (or keep dumb).
: >"$tool_log"
out=$(env -i PATH="/usr/bin:/bin" HOME="$TMP/home" LC_ALL=C TERM=kmscon \
  TOM_IMAGE_ROOT="$boot_root" TOM_BOOT_BACKEND=systemd-boot \
  TOM_LIMINE_MKINITCPIO="$TMP/limine-mkinitcpio" \
  TOM_MKINITCPIO="$TMP/mkinitcpio" TOM_UKIFY="$TMP/ukify" \
  "$PROJECT_ROOT/bin/tom-boot-rebuild")
assert_contains "$(grep '^mkinitcpio ' "$tool_log")" "TERM=linux" "mkinitcpio overrides kmscon TERM"
assert_contains "$(grep '^ukify ' "$tool_log")" "TERM=linux" "ukify overrides kmscon TERM"
: >"$tool_log"
out=$(env -i PATH="/usr/bin:/bin" HOME="$TMP/home" LC_ALL=C TERM=dumb \
  TOM_IMAGE_ROOT="$boot_root" TOM_BOOT_BACKEND=initramfs \
  TOM_LIMINE_MKINITCPIO="$TMP/limine-mkinitcpio" \
  TOM_MKINITCPIO="$TMP/mkinitcpio" TOM_UKIFY="$TMP/ukify" \
  "$PROJECT_ROOT/bin/tom-boot-rebuild")
assert_contains "$(grep '^mkinitcpio ' "$tool_log")" "TERM=dumb" "mkinitcpio keeps dumb TERM"
pass "boot tools replace kmscon TERM with linux and preserve dumb"

# Failing tool or mkinitcpio failure line fails the command.
touch "$TMP/fail-limine-mkinitcpio"
if out=$(run_boot limine 2>&1); then
  fail "failing limine-mkinitcpio must fail the rebuild"
fi
assert_contains "$out" "limine-mkinitcpio failed to rebuild boot images" "limine failure message"
rm -f "$TMP/fail-limine-mkinitcpio"
touch "$TMP/limine-mkinitcpio-log-fail"
if out=$(run_boot limine 2>&1); then
  fail "limine-mkinitcpio failure line must fail the rebuild"
fi
assert_contains "$out" "limine-mkinitcpio failed to rebuild boot images" "limine log failure message"
rm -f "$TMP/limine-mkinitcpio-log-fail"
pass "limine rebuild failures are detected and reported"

# Pre-hook exit >=100 stops the build before tools run.
cat >"$boot_root/etc/boot/hooks/pre.d/20-stop.sh" <<'SH'
#!/bin/bash
exit 100
SH
chmod +x "$boot_root/etc/boot/hooks/pre.d/20-stop.sh"
: >"$tool_log"
if out=$(run_boot limine 2>&1); then
  fail "pre-hook exit 100 must stop the rebuild"
fi
assert_contains "$out" "boot hook" "pre-hook failure message"
[[ ! -s $tool_log ]] || fail "pre-hook failure must run no boot tools"
rm -f "$boot_root/etc/boot/hooks/pre.d/20-stop.sh"
pass "a boot pre-hook failing with 100 stops the rebuild"

# --- systemd-boot backend: mkinitcpio + ukify per kernel ---------------------
: >"$tool_log"
out=$(run_boot systemd-boot)
assert_contains "$out" "Rebuilding boot images (backend: systemd-boot)" "systemd-boot output"
assert_contains "$out" "Boot images rebuilt." "systemd-boot completion"
assert_contains "$(cat "$tool_log")" "mkinitcpio -P" "systemd-boot runs mkinitcpio -P"
ukify_line=$(grep '^ukify ' "$tool_log" || true)
assert_contains "$ukify_line" "build" "ukify build invoked"
assert_contains "$ukify_line" "--linux=$boot_root/usr/lib/modules/6.12-tom/vmlinuz" "ukify linux path"
assert_contains "$ukify_line" "--initrd=$boot_root/boot/initramfs-linux-tom.img" "ukify initrd path"
assert_contains "$ukify_line" "--config=$boot_root/etc/kernel/uki.conf" "ukify config"
assert_contains "$ukify_line" "--cmdline=root=/dev/vda2 rw" "ukify cmdline"
assert_contains "$ukify_line" "--output=$boot_root/boot/EFI/Linux/tom-linux-tom-6.12-tom.efi" "ukify output path"
pass "systemd-boot backend rebuilds initramfs and UKI with ukify"

# Hardware cmdline drop-ins merge into the UKI cmdline (deduplicated), using
# the tom-boot-chain base cmdline when present.
cmd_root="$TMP/cmd-root"
mkdir -p "$cmd_root/etc/mkinitcpio.conf.d" "$cmd_root/etc/kernel" \
  "$cmd_root/etc/cmdline.d" "$cmd_root/etc/limine-entry-tool.d" \
  "$cmd_root/usr/lib/modules/6.12-tom" "$cmd_root/boot" "$cmd_root/var/lib/tom/boot"
printf 'linux-tom\n' >"$cmd_root/usr/lib/modules/6.12-tom/pkgbase"
printf 'vmlinuz\n' >"$cmd_root/usr/lib/modules/6.12-tom/vmlinuz"
printf '[UKI]\n' >"$cmd_root/etc/kernel/uki.conf"
printf 'root=/dev/vda2 rw\n' >"$cmd_root/var/lib/tom/boot/base-cmdline"
printf 'quiet acpi_osi=Linux\n' >"$cmd_root/etc/cmdline.d/10-hardware.conf"
printf 'KERNEL_CMDLINE[default]+=" intel_iommu=on quiet"\n' >"$cmd_root/etc/limine-entry-tool.d/20-hardware.conf"
: >"$tool_log"
out=$(env -i PATH="/usr/bin:/bin" HOME="$TMP/home" LC_ALL=C \
  TOM_IMAGE_ROOT="$cmd_root" TOM_BOOT_BACKEND=systemd-boot \
  TOM_LIMINE_MKINITCPIO="$TMP/limine-mkinitcpio" \
  TOM_MKINITCPIO="$TMP/mkinitcpio" TOM_UKIFY="$TMP/ukify" \
  "$PROJECT_ROOT/bin/tom-boot-rebuild")
ukify_line=$(grep '^ukify ' "$tool_log" || true)
assert_contains "$ukify_line" "--cmdline=root=/dev/vda2 rw quiet acpi_osi=Linux intel_iommu=on" "merged hardware cmdline"
assert_eq "$(grep -o 'quiet' <<<"$ukify_line" | wc -l | tr -d ' ')" "1" "deduplicated cmdline tokens"
pass "UKI rebuild merges hardware cmdline drop-ins from the boot-chain base cmdline"

: >"$tool_log"
out=$(run_boot initramfs)
assert_contains "$out" "Rebuilding boot images (backend: initramfs)" "initramfs output"
assert_contains "$(cat "$tool_log")" "mkinitcpio -P" "initramfs rebuild runs mkinitcpio -P"
if grep -q '^ukify ' "$tool_log"; then
  fail "initramfs backend must not invoke ukify"
fi
pass "initramfs backend runs mkinitcpio -P only"

touch "$TMP/fail-ukify"
if out=$(run_boot systemd-boot 2>&1); then
  rm -f "$TMP/fail-ukify"
  fail "failing ukify must fail the rebuild"
fi
rm -f "$TMP/fail-ukify"
assert_contains "$out" "ukify failed to build" "ukify failure message"
pass "ukify failure fails the systemd-boot rebuild"

# --- auto in a fixture without tools reports none; live root needs tooling ---
no_tool_bin="$TMP/no-tool-bin"
mkdir -p "$no_tool_bin"
for tool in dirname cksum awk; do
  ln -sf "$(command -v "$tool")" "$no_tool_bin/$tool"
done
out=$(env -i PATH="$no_tool_bin" HOME="$TMP/home" LC_ALL=C \
  TOM_IMAGE_ROOT="$boot_root" TOM_BOOT_BACKEND=auto \
  "$PROJECT_ROOT/bin/tom-boot-rebuild" --dry-run)
assert_contains "$out" "backend: none" "auto fixture no-tool dry-run"
out=$(env -i PATH="$no_tool_bin" HOME="$TMP/home" LC_ALL=C \
  TOM_IMAGE_ROOT="$boot_root" TOM_BOOT_BACKEND=auto \
  "$PROJECT_ROOT/bin/tom-boot-rebuild")
assert_contains "$out" "Boot image rebuild skipped: no boot tooling found" "auto fixture skip"
pass "auto backend skips cleanly in a fixture with no boot tools"

if out=$(env -i PATH="/usr/bin:/bin" HOME="$TMP/home" LC_ALL=C \
  "$PROJECT_ROOT/bin/tom-boot-rebuild" 2>&1); then
  fail "unprivileged boot rebuild without fixture root must fail"
fi
assert_contains "$out" "must run as root" "boot rebuild root requirement"
pass "tom-boot-rebuild requires root or a fixture root"

# --- integration with deferred provisioning ----------------------------------
make_world() {
  local root=$1
  mkdir -p "$root/bin" "$root/proc" "$root/sys/bus/pci/devices/0000:01:00.0" \
    "$root/sys/class/drm" "$root/sys/class/power_supply" \
    "$root/sys/class/power_supply/BAT0" "$root/sys/bus/acpi/devices/NVDA0820:00" \
    "$root/run/udev/data" "$root/dev" "$root/usr/share/vulkan/icd.d" \
    "$root/usr/share/tom/platform" "$root/etc/tom"
  cat >"$root/bin/uname" <<'SH'
#!/bin/bash
[[ ${1:-} == -m ]] && { echo x86_64; exit 0; }
exec /usr/bin/uname "$@"
SH
  cat >"$root/bin/systemd-detect-virt" <<'SH'
#!/bin/bash
exit 1
SH
  chmod +x "$root/bin/uname" "$root/bin/systemd-detect-virt"
  printf '0x10de\n' >"$root/sys/bus/pci/devices/0000:01:00.0/vendor"
  printf '0x2684\n' >"$root/sys/bus/pci/devices/0000:01:00.0/device"
  printf '0x030000\n' >"$root/sys/bus/pci/devices/0000:01:00.0/class"
  printf '1\n' >"$root/sys/class/power_supply/BAT0/present"
  printf 'Battery\n' >"$root/sys/class/power_supply/BAT0/type"
  cat >"$root/bin/limine-mkinitcpio" <<SH
#!/bin/bash
printf 'limine-mkinitcpio called\n' >>"$root/boot-calls.log"
[[ ! -e "$root/fail-boot" ]] || { echo "limine rebuild failed" >&2; exit 1; }
SH
  chmod +x "$root/bin/limine-mkinitcpio"
}
write_manifest() {
  local root=$1
  mkdir -p "$root/var/lib/tom/image"
  printf 'format=1\nplatform=x86\n' >"$root/var/lib/tom/image/target"
  chmod 0755 "$root/var/lib/tom/image"
  chmod 0644 "$root/var/lib/tom/image/target"
}
provision_env() {
  local root=$1
  shift
  env -i PATH="$root/bin:$PROJECT_ROOT/bin:/usr/bin:/bin" HOME="$root" LC_ALL=C \
    TOM_ROOT="$root" TOM_PROC_ROOT="$root/proc" TOM_SYS_ROOT="$root/sys" \
    TOM_PKG_BACKEND=mock TOM_BOOT_BACKEND=limine "$@"
}

# Deferred step changes mkinitcpio/modprobe inputs -> rebuild once, clean marker.
prov="$TMP/prov"
make_world "$prov"
write_manifest "$prov"
mkdir -p "$prov/var/lib/tom/image"
printf 'install/hardware/nvidia.sh\n' >"$prov/var/lib/tom/image/deferred-steps"
chmod 0644 "$prov/var/lib/tom/image/deferred-steps"
out=$(provision_env "$prov" "$PROJECT_ROOT/bin/tom-provision-hardware")
assert_contains "$out" "Rebuilding the initramfs and UKI for the deferred hardware setup" "provision rebuild trigger"
assert_contains "$out" "Rebuilding boot images (backend: limine)" "provision rebuild runs limine"
assert_contains "$out" "Deferred hardware setup is complete" "provision completes after rebuild"
assert_contains "$(cat "$prov/boot-calls.log" 2>/dev/null || true)" "limine-mkinitcpio called" "provision invoked limine"
[[ ! -e $prov/var/lib/tom/image/initramfs-inputs ]] || fail "successful rebuild must clear the initramfs baseline"
[[ ! -e $prov/var/lib/tom/image/boot-rebuild ]] || fail "successful rebuild must clear the boot rebuild marker"
pass "deferred provisioning rebuilds boot images after config changes"

# Rebuild failure keeps baseline/marker and queue so the next run retries.
failprov="$TMP/failprov"
make_world "$failprov"
write_manifest "$failprov"
mkdir -p "$failprov/var/lib/tom/image"
printf 'install/hardware/nvidia.sh\n' >"$failprov/var/lib/tom/image/deferred-steps"
chmod 0644 "$failprov/var/lib/tom/image/deferred-steps"
touch "$failprov/fail-boot"
rc=0
out=$(provision_env "$failprov" "$PROJECT_ROOT/bin/tom-provision-hardware" 2>&1) || rc=$?
(( rc == 1 )) || fail "rebuild failure must exit 1 (got $rc)" "$out"
assert_contains "$out" "initramfs/UKI rebuild failed; the next run retries it" "rebuild failure message"
[[ -f $failprov/var/lib/tom/image/initramfs-inputs ]] || fail "failed rebuild keeps the baseline"
[[ -e $failprov/var/lib/tom/image/deferred-steps ]] || fail "failed rebuild keeps the queue for retry"
assert_contains "$(cat "$failprov/boot-calls.log" 2>/dev/null || true)" "limine-mkinitcpio called" "failed rebuild invoked limine"
rm -f "$failprov/fail-boot"
out=$(provision_env "$failprov" "$PROJECT_ROOT/bin/tom-provision-hardware")
assert_contains "$out" "Deferred hardware setup is complete" "retry rebuild completes"
[[ ! -e $failprov/var/lib/tom/image/initramfs-inputs ]] || fail "retry clears baseline"
[[ ! -e $failprov/var/lib/tom/image/deferred-steps ]] || fail "retry removes queue"
pass "a failed boot rebuild stays pending and retries on the next run"

# Marker request alone triggers a rebuild even when no initramfs input changed.
markerprov="$TMP/markerprov"
make_world "$markerprov"
write_manifest "$markerprov"
mkdir -p "$markerprov/var/lib/tom/image"
printf 'install/hardware/low-memory.sh\n' >"$markerprov/var/lib/tom/image/deferred-steps"
chmod 0644 "$markerprov/var/lib/tom/image/deferred-steps"
: >"$markerprov/var/lib/tom/image/boot-rebuild"
printf 'MemTotal:        4000000 kB\n' >"$markerprov/proc/meminfo"
out=$(provision_env "$markerprov" "$PROJECT_ROOT/bin/tom-provision-hardware")
assert_contains "$out" "Rebuilding the initramfs and UKI for the deferred hardware setup" "marker triggers rebuild"
assert_contains "$(cat "$markerprov/boot-calls.log" 2>/dev/null || true)" "limine-mkinitcpio called" "marker rebuild invoked limine"
pass "a boot-rebuild marker requests one rebuild even without input changes"

# Immediate apply rebuilds after its leaves change boot inputs.
apply="$TMP/apply"
make_world "$apply"
out=$(provision_env "$apply" "$PROJECT_ROOT/bin/tom-apply-hardware")
assert_contains "$out" "Hardware setup applied." "immediate apply completes"
assert_contains "$(cat "$apply/boot-calls.log" 2>/dev/null || true)" "limine-mkinitcpio called" "immediate apply rebuilt boot images"
pass "immediate apply rebuilds boot images after hardware leaf changes"

echo
echo "S0 boot rebuild checks passed."
