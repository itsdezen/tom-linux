#!/bin/bash
# S0 (hardware rollcall) — read-only hardware audit JSON schema, fixtures, hints.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

assert_file "$PROJECT_ROOT/bin/tom-rollcall"
assert_file "$PROJECT_ROOT/lib/tom/hw-rollcall.schema.json"
python3 -m json.tool "$PROJECT_ROOT/lib/tom/hw-rollcall.schema.json" >/dev/null ||
  fail "rollcall schema JSON parses"
pass "rollcall schema JSON parses"

make_world() {
  local root=$1 arch=$2
  mkdir -p "$root/bin" "$root/proc" "$root/sys" "$root/dev" \
    "$root/run/udev/data" "$root/usr/share/vulkan/icd.d" "$root/usr/share/tom/platform"
  cat >"$root/bin/uname" <<SH
#!/bin/bash
[[ \${1:-} == -m ]] && { echo $arch; exit 0; }
exec /usr/bin/uname "\$@"
SH
  cat >"$root/bin/v4l2-ctl" <<'SH'
#!/bin/bash
exit 1
SH
  chmod +x "$root/bin/uname" "$root/bin/v4l2-ctl"
}

world_env() {
  local root=$1
  printf '%s\n' \
    "PATH=$root/bin:$PROJECT_ROOT/bin:/usr/bin:/bin" \
    "TOM_PROC_ROOT=$root/proc" \
    "TOM_SYS_ROOT=$root/sys" \
    "TOM_IMAGE_ROOT=$root" \
    "TOM_DEV_PATH=$root/dev" \
    "TOM_UDEV_DATA_PATH=$root/run/udev/data" \
    "TOM_VULKAN_ICD_DIR=$root/usr/share/vulkan/icd.d" \
    "TOM_PLATFORM_DIR=$root/usr/share/tom/platform"
}

run_rollcall_world() {
  local root=$1
  shift
  local envs=()
  while IFS= read -r line; do
    envs+=("$line")
  done < <(world_env "$root")
  env -i "${envs[@]}" HOME="$root" "$PROJECT_ROOT/bin/tom-rollcall" "$@"
}

check_schema() {
  local json_file=$1 label=$2 errors
  errors=$(jq -r --slurpfile schema "$PROJECT_ROOT/lib/tom/hw-rollcall.schema.json" \
    -f "$PROJECT_ROOT/lib/tom/validate.jq" "$json_file")
  if [[ -n $errors ]]; then
    printf '%s\n' "$errors" >&2
    fail "$label: rollcall JSON does not match schema"
  fi
  pass "$label: rollcall JSON matches schema"
}

jq_true() {
  local json=$1 filter=$2 label=$3
  if ! jq -e "$filter" >/dev/null <<<"$json"; then
    fail "$label (jq filter: $filter)"
  fi
  pass "$label"
}

# --- Full fixture world: Nvidia desktop with all subsystems represented -------
full="$TMP/full"
make_world "$full" x86_64
mkdir -p "$full/sys/bus/pci/devices/0000:01:00.0"
printf '0x10de\n' >"$full/sys/bus/pci/devices/0000:01:00.0/vendor"
printf '0x2684\n' >"$full/sys/bus/pci/devices/0000:01:00.0/device"
printf '0x030000\n' >"$full/sys/bus/pci/devices/0000:01:00.0/class"
ln -s ../../../bus/pci/drivers/nvidia "$full/sys/bus/pci/devices/0000:01:00.0/driver"
mkdir -p "$full/sys/class/drm/card0/device"
ln -s ../../../../bus/platform/drivers/nvidia "$full/sys/class/drm/card0/device/driver"

mkdir -p "$full/sys/class/net/wlan0/wireless" "$full/sys/class/net/wlan0/device" \
  "$full/sys/class/net/eth0/device"
printf '1\n' >"$full/sys/class/net/eth0/type"
ln -s ../../../../bus/pci/drivers/iwlwifi "$full/sys/class/net/wlan0/device/driver"
ln -s ../../../../bus/pci/drivers/e1000e "$full/sys/class/net/eth0/device/driver"

mkdir -p "$full/sys/class/sound/card0/device"
printf 'PCH\n' >"$full/sys/class/sound/card0/id"
ln -s ../../../../bus/pci/drivers/snd_hda_intel "$full/sys/class/sound/card0/device/driver"

mkdir -p "$full/sys/class/video4linux/video0/device"
printf '81:0\n' >"$full/sys/class/video4linux/video0/dev"
: >"$full/dev/video0"
printf 'E:ID_V4L_CAPABILITIES=:capture:\n' >"$full/run/udev/data/c81:0"
mkdir -p "$full/sys/bus/usb/devices/1-3"
printf 'Goodix Fingerprint USB Device\n' >"$full/sys/bus/usb/devices/1-3/product"
mkdir -p "$full/sys/class/tpmrm/tpmrm0"

mkdir -p "$full/sys/class/power_supply/BAT0" "$full/sys/class/power_supply/AC"
printf '1\n' >"$full/sys/class/power_supply/BAT0/present"
printf 'Battery\n' >"$full/sys/class/power_supply/BAT0/type"
printf 'System\n' >"$full/sys/class/power_supply/BAT0/scope"
printf 'Mains\n' >"$full/sys/class/power_supply/AC/type"
printf 'System\n' >"$full/sys/class/power_supply/AC/scope"
mkdir -p "$full/proc/acpi/button/lid/LID0"
printf 'state: open\n' >"$full/proc/acpi/button/lid/LID0/state"

printf '/dev/nvme0n1p2 / btrfs rw,relatime 0 0\n' >"$full/proc/mounts"
printf 'nodev\tsysfs\nnodev\ttmpfs\n\text4\n\tbtrfs\n' >"$full/proc/filesystems"
mkdir -p "$full/sys/block/nvme0n1/queue"
printf '1953525168\n' >"$full/sys/block/nvme0n1/size"
printf '0\n' >"$full/sys/block/nvme0n1/removable"
printf '0\n' >"$full/sys/block/nvme0n1/queue/rotational"
printf '{}\n' >"$full/usr/share/vulkan/icd.d/nvidia_icd.json"
cat >"$full/bin/systemd-detect-virt" <<'SH'
#!/bin/bash
exit 1
SH
chmod +x "$full/bin/systemd-detect-virt"

before_tree=$(find "$full" | LC_ALL=C sort)
json_out="$TMP/full.json"
run_rollcall_world "$full" --json >"$json_out"
check_schema "$json_out" "full fixture"
json=$(cat "$json_out")
jq_true "$json" '.schema == 1 and .platform == "x86" and .virtual_machine == false' "platform and non-VM fields"
jq_true "$json" '.apple_silicon == {"present":false,"model":null,"board":null,"soc":null,"compatible":[]}' "non-Apple rollcall Apple fields"
jq_true "$json" '.graphics.gpus == [{"vendor":"0x10de","device":"0x2684","class":"0x030000","driver":"nvidia"}]' "GPU inventory"
jq_true "$json" '.graphics.vendors == {"nvidia":true,"intel":false,"amd":false,"apple":false,"mali":false}' "GPU vendor flags"
jq_true "$json" '.graphics.drm_drivers == ["nvidia"] and .graphics.vulkan == true' "DRM and Vulkan"
jq_true "$json" '.network.interfaces == [{"name":"eth0","kind":"ethernet","driver":"e1000e"},{"name":"wlan0","kind":"wifi","driver":"iwlwifi"}]' "network interfaces"
jq_true "$json" '.audio.cards == [{"id":"PCH","driver":"snd_hda_intel"}] and .audio.intel_sof == false' "audio cards"
jq_true "$json" '.camera == {"webcam":true,"video_nodes":["video0"]}' "camera"
jq_true "$json" '.fingerprint.present == true and .tpm2.present == true' "fingerprint and TPM2"
jq_true "$json" '.power.battery == true and .power.laptop == true and (.power.supplies | length) == 2' "power"
jq_true "$json" '.storage.root_fstype == "btrfs"' "root filesystem"
jq_true "$json" '.storage.block_devices == [{"name":"nvme0n1","size_bytes":1000204886016,"removable":false,"rotational":false}]' "block devices"
jq_true "$json" '(.storage.filesystems | index("btrfs")) != null and (.storage.filesystems | index("sysfs")) != null' "supported filesystems"
jq_true "$json" '.hints == []' "no hints on healthy fixture"

after_tree=$(find "$full" | LC_ALL=C sort)
assert_eq "$after_tree" "$before_tree" "rollcall leaves fixture tree unchanged"
pass "rollcall is read-only"

human=$(run_rollcall_world "$full")
assert_contains "$human" "Tom hardware rollcall" "human rollcall title"
assert_contains "$human" "platform: x86" "human rollcall platform"
assert_contains "$human" "graphics vendors: nvidia" "human rollcall vendors"
assert_contains "$human" "drm drivers: nvidia" "human rollcall DRM"
assert_contains "$human" "webcam: yes" "human rollcall webcam"
assert_contains "$human" "root=btrfs" "human rollcall storage"
assert_contains "$human" "hints: none" "human rollcall hints"
pass "human rollcall reports the fixture cleanly"

# --- Hints world: unbound NVIDIA + unknown vendor, WiFi card, dead video node --
hints_world="$TMP/hints"
make_world "$hints_world" aarch64
mkdir -p "$hints_world/proc/device-tree" "$hints_world/sys/firmware/devicetree/base"
printf '%s\0' apple,j314s apple,t6000 apple,arm-platform >"$hints_world/proc/device-tree/compatible"
printf '%s\0' apple,j314s apple,t6000 apple,arm-platform >"$hints_world/sys/firmware/devicetree/base/compatible"
printf 'Apple MacBook Pro (16-inch, 2021)\n' >"$hints_world/sys/firmware/devicetree/base/model"
mkdir -p "$hints_world/sys/bus/pci/devices/0000:01:00.0" \
  "$hints_world/sys/bus/pci/devices/0000:02:00.0" \
  "$hints_world/sys/bus/pci/devices/0000:03:00.0" \
  "$hints_world/sys/class/video4linux/video9"
printf '0x10de\n' >"$hints_world/sys/bus/pci/devices/0000:01:00.0/vendor"
printf '0x1b80\n' >"$hints_world/sys/bus/pci/devices/0000:01:00.0/device"
printf '0x030000\n' >"$hints_world/sys/bus/pci/devices/0000:01:00.0/class"
printf '0x1234\n' >"$hints_world/sys/bus/pci/devices/0000:02:00.0/vendor"
printf '0x5678\n' >"$hints_world/sys/bus/pci/devices/0000:02:00.0/device"
printf '0x038000\n' >"$hints_world/sys/bus/pci/devices/0000:02:00.0/class"
printf '0x8086\n' >"$hints_world/sys/bus/pci/devices/0000:03:00.0/vendor"
printf '0x272b\n' >"$hints_world/sys/bus/pci/devices/0000:03:00.0/device"
printf '0x028000\n' >"$hints_world/sys/bus/pci/devices/0000:03:00.0/class"
printf '81:9\n' >"$hints_world/sys/class/video4linux/video9/dev"
cat >"$hints_world/bin/systemd-detect-virt" <<'SH'
#!/bin/bash
exit 0
SH
chmod +x "$hints_world/bin/systemd-detect-virt"

hints_json_file="$TMP/hints.json"
run_rollcall_world "$hints_world" --json >"$hints_json_file"
check_schema "$hints_json_file" "hints fixture"
hints_json=$(cat "$hints_json_file")
jq_true "$hints_json" '.platform == "aarch64-apple" and .virtual_machine == true' "hints platform and VM"
jq_true "$hints_json" '.apple_silicon.present == true and .apple_silicon.model == "Apple MacBook Pro (16-inch, 2021)" and .apple_silicon.board == "apple,j314s" and .apple_silicon.soc == "apple,t6000"' "hints Apple Silicon identity"
jq_true "$hints_json" '.apple_silicon.compatible == ["apple,arm-platform","apple,j314s","apple,t6000"]' "hints Apple Silicon compatible tokens"
jq_true "$hints_json" '.graphics.vendors.nvidia == true and (.graphics.gpus | length) == 2' "hints GPU inventory"
jq_true "$hints_json" '.hints | index("GPU detected without a bound driver") != null' "unbound GPU hint"
jq_true "$hints_json" '.hints | index("GPU vendor 0x1234 is not recognised by Tom hardware setup") != null' "unknown GPU vendor hint"
jq_true "$hints_json" '.hints | index("NVIDIA GPU present without an NVIDIA or nouveau driver") != null' "NVIDIA driver hint"
jq_true "$hints_json" '.hints | index("Wi-Fi hardware found without a wireless interface") != null' "Wi-Fi driver hint"
jq_true "$hints_json" '.hints | index("video device nodes exist but no capture-capable webcam was found") != null' "webcam hint"
jq_true "$hints_json" '.storage.root_fstype == "unknown" and .storage.block_devices == []' "empty storage defaults"
pass "rollcall reports unknown/unsupported hardware hints"

# --- Platform contradiction becomes unknown platform hint --------------------
unknown_world="$TMP/unknown"
make_world "$unknown_world" aarch64
mkdir -p "$unknown_world/proc/device-tree"
printf '%s\0' apple,j314s qcom,x1e80100 >"$unknown_world/proc/device-tree/compatible"
printf 'nodev\tsysfs\n' >"$unknown_world/proc/filesystems"
unknown_json_file="$TMP/unknown.json"
run_rollcall_world "$unknown_world" --json >"$unknown_json_file"
check_schema "$unknown_json_file" "unknown platform fixture"
unknown_json=$(cat "$unknown_json_file")
jq_true "$unknown_json" '.platform == "unknown"' "contradictory platform reports unknown"
jq_true "$unknown_json" '.hints | index("platform could not be determined") != null' "unknown platform hint"
jq_true "$unknown_json" '.hints | index("no GPU detected; software rendering may be required") != null' "no GPU hint"

out=$("$PROJECT_ROOT/bin/tom-rollcall" --help)
assert_contains "$out" "tom rollcall [--json]" "rollcall help"
assert_cmd_fails "rollcall rejects unknown option" "$PROJECT_ROOT/bin/tom-rollcall" --bogus

# --- Root ignores fixture roots -------------------------------------------------
root_runner=()
if (( EUID != 0 )); then
  if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true 2>/dev/null; then
    root_runner=(unshare --user --map-root-user)
  fi
fi
if (( EUID == 0 )) || (( ${#root_runner[@]} > 0 )); then
  live_platform=$("${root_runner[@]}" "$PROJECT_ROOT/bin/tom-hw-platform") ||
    fail "root detects live platform for rollcall probe"
  root_json=$(env -i PATH="$hints_world/bin:/usr/bin:/bin" \
    TOM_PROC_ROOT="$hints_world/proc" TOM_SYS_ROOT="$hints_world/sys" TOM_IMAGE_ROOT="$hints_world" \
    "${root_runner[@]}" "$PROJECT_ROOT/bin/tom-rollcall" --json) ||
    fail "root runs rollcall with hostile fixture env"
  actual_platform=$(jq -r '.platform' <<<"$root_json")
  assert_eq "$actual_platform" "$live_platform" "root rollcall ignores fixture roots"
else
  skip "root rollcall ignores fixture roots" "no unprivileged user namespaces on this host"
fi

echo
echo "S0 hardware rollcall checks passed."
