#!/bin/bash
# Hardware layer helpers shared by tom-hw-* predicates and install/hardware leaves.
#
# Fixture roots are for unprivileged tests: TOM_PROC_ROOT, TOM_SYS_ROOT and
# TOM_IMAGE_ROOT (platform detector) plus path overrides such as
# TOM_PCI_DEVICES_PATH. Root always reads the live system paths; the fixture
# variables are ignored there.

# shellcheck shell=bash

# Resolve a path below /proc, honoring TOM_PROC_ROOT for unprivileged fixtures.
tom_hw_proc_path() {
  local rel=${1#/} root
  if (( EUID != 0 )) && [[ -n ${TOM_PROC_ROOT:-} ]]; then
    root=${TOM_PROC_ROOT%/}
    if [[ -z $rel ]]; then printf '%s' "$root"; else printf '%s/%s' "$root" "$rel"; fi
  else
    if [[ -z $rel ]]; then printf '/proc'; else printf '/proc/%s' "$rel"; fi
  fi
}

# Resolve a path below /sys, honoring TOM_SYS_ROOT for unprivileged fixtures.
tom_hw_sys_path() {
  local rel=${1#/} root
  if (( EUID != 0 )) && [[ -n ${TOM_SYS_ROOT:-} ]]; then
    root=${TOM_SYS_ROOT%/}
    if [[ -z $rel ]]; then printf '%s' "$root"; else printf '%s/%s' "$root" "$rel"; fi
  else
    if [[ -z $rel ]]; then printf '/sys'; else printf '/sys/%s' "$rel"; fi
  fi
}

# Print the value of env override VAR when set for an unprivileged fixture, or
# DEFAULT. Root always gets DEFAULT so exported variables cannot steer it.
tom_hw_env_path() {
  local var=$1 default=$2
  if (( EUID != 0 )) && [[ -n ${!var:-} ]]; then
    printf '%s' "${!var}"
  else
    printf '%s' "$default"
  fi
}

# Install a package through the shared package helper. Leaf scripts can set
# TOM_PKG_DEFER=1 with TOM_PKG_QUEUE_FILE to queue packages for image builds
# instead of invoking pacman immediately.
tom_hw_pkg_add() {
  (( $# > 0 )) || return 0
  if [[ ${TOM_PKG_DEFER:-0} == 1 && -n ${TOM_PKG_QUEUE_FILE:-} ]]; then
    printf '%s\n' "$@" >>"$TOM_PKG_QUEUE_FILE"
    return 0
  fi
  if [[ -n ${TOM_PKG_PENDING_FILE:-} ]]; then
    local package available=()
    for package in "$@"; do
      if tom_hw_pkg_present "$package" || tom_hw_pkg_offered "$package"; then
        available+=("$package")
      else
        echo "Hardware package $package is in no repository of this system; noted as pending" >&2
        printf '%s\n' "$package" >>"$TOM_PKG_PENDING_FILE" || return 1
      fi
    done
    (( ${#available[@]} > 0 )) || return 0
    set -- "${available[@]}"
  fi
  tom-pkg-add "$@"
}

# Return success when a configured repository has package $1. An offline first
# boot has no repository, and trying again there can never succeed.
tom_hw_pkg_offered() {
  [[ ${TOM_PKG_BACKEND:-${TOM_PACKAGE_BACKEND:-mock}} == pacman ]] || return 0
  pacman -Si -- "$1" >/dev/null 2>&1
}

# Return success when package $1 is installed. Uses tom-pkg-present when the
# package helper provides it, otherwise falls back to pacman -Q.
tom_hw_pkg_present() {
  local package=$1
  if command -v tom-pkg-present >/dev/null 2>&1; then
    tom-pkg-present "$package"
    return
  fi
  if command -v pacman >/dev/null 2>&1; then
    pacman -Q -- "$package" >/dev/null 2>&1
    return
  fi
  return 1
}

# Enable a systemd service, or append it to TOM_SERVICE_QUEUE_FILE when the
# caller is queuing changes for a deferred image build.
tom_hw_service_enable() {
  local service=$1
  if [[ -n ${TOM_SERVICE_QUEUE_FILE:-} ]]; then
    printf '%s\n' "$service" >>"$TOM_SERVICE_QUEUE_FILE"
    return 0
  fi
  if ! tom_hw_live; then
    # Fixture runs (provisioning/immediate apply) never touch host systemd.
    return 0
  fi
  if command -v systemctl >/dev/null 2>&1; then
    if ! tom_hw_unit_installed "$service"; then
      echo "Not enabling $service: it is not installed" >&2
      return 0
    fi
    systemctl enable "$service"
  fi
}

# Return success when systemd has a unit file for $1. An optional driver may be
# missing, and enabling its service would fail on every attempt.
tom_hw_unit_installed() {
  local dir
  for dir in /etc/systemd/system /run/systemd/system /usr/lib/systemd/system; do
    [[ -e $dir/$1 ]] && return 0
  done
  return 1
}

# Lowercase ASCII tokens portably; Bash 3.2 on a macOS test host lacks ${v,,}.
tom_hw_lc() {
  printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]'
}

# Return success when running against the live system (no fixture roots).
# Leaves use this to keep host-only commands (modprobe, udevadm, systemctl
# live actions) out of unprivileged fixture tests.
tom_hw_live() {
  [[ -z ${TOM_TARGET_ROOT:-} && -z ${TOM_PROC_ROOT:-} && -z ${TOM_SYS_ROOT:-} && -z ${TOM_IMAGE_ROOT:-} ]]
}

# Directory under the target root with an optional fixture override variable.
tom_hw_target_dir() {
  local var=$1 rel=$2
  tom_hw_env_path "$var" "$(tom_target_path "$rel")"
}

# Install a file with mode $1, creating its destination directory like GNU
# install -D (BSD install on macOS lacks -D).
tom_hw_install() {
  local mode=$1 dest
  shift
  (( $# >= 2 )) || return 1
  dest=${!#}
  mkdir -p "$(dirname -- "$dest")" || return 1
  install -m "$mode" "$@"
}

# Write std input atomically to $1 with mode 0644, creating parent directories.
tom_hw_write_file() {
  local dest=$1 tmp
  mkdir -p "$(dirname -- "$dest")" || return 1
  tmp=$(mktemp "$(dirname -- "$dest")/.$(basename -- "$dest").XXXXXX") || return 1
  if cat >"$tmp" && chmod 0644 "$tmp" && mv -f "$tmp" "$dest"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# Managed boot cmdline group in the bootloader drop-in directory. Uses Limine's
# drop-in format until the boot layer selects another backend.
tom_hw_boot_cmdline() {
  local action=${1:-} name=${2:-} dir file params
  dir=$(tom_hw_env_path TOM_BOOT_LIMINE_DROPINS "$(tom_target_path /etc/limine-entry-tool.d)")
  case "$action" in
    set | unset | get) ;;
    *)
      echo "Usage: tom_hw_boot_cmdline set NAME PARAMS... | unset NAME | get NAME" >&2
      return 2
      ;;
  esac
  [[ $name =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || {
    echo "Invalid boot cmdline group name: $name" >&2
    return 2
  }
  file="$dir/$name.conf"
  case $action in
    set)
      (($# >= 3)) || return 2
      shift 2
      params=$*
      [[ $params != *'"'* && $params != *$'\n'* ]] || {
        echo "Boot cmdline parameters cannot contain quotes or newlines" >&2
        return 2
      }
      mkdir -p "$dir" || return 1
      printf 'KERNEL_CMDLINE[default]+=" %s"\n' "$params" | tom_hw_write_file "$file" || return 1
      tom_hw_boot_rebuild_request
      ;;
    unset)
      rm -f "$file"
      tom_hw_boot_rebuild_request
      ;;
    get)
      if [[ -r $file ]]; then
        sed -n 's/^KERNEL_CMDLINE\[default\]+="[[:space:]]*\(.*\)"[[:space:]]*$/\1/p' "$file"
      fi
      ;;
  esac
}

# Mark that a boot image rebuild is needed when the caller provides a marker.
tom_hw_boot_rebuild_request() {
  if [[ -n ${TOM_IMAGE_BOOT_REBUILD:-} ]]; then
    mkdir -p "$(dirname -- "$TOM_IMAGE_BOOT_REBUILD")" 2>/dev/null || true
    : >"$TOM_IMAGE_BOOT_REBUILD" 2>/dev/null || true
  fi
}

tom_hw_boot_backend() {
  printf '%s\n' "${TOM_BOOT_BACKEND:-limine}"
}

# Queue a package removal when deferred, otherwise call tom-pkg-drop.
tom_hw_pkg_drop() {
  (( $# > 0 )) || return 0
  if [[ -n ${TOM_PKG_DROP_QUEUE_FILE:-} ]]; then
    printf '%s\n' "$*" >>"$TOM_PKG_DROP_QUEUE_FILE"
    return 0
  fi
  if command -v tom-pkg-drop >/dev/null 2>&1; then
    tom-pkg-drop "$@"
  fi
}

# Disable services only on the live system; fixture runs never touch host units.
tom_hw_service_disable() {
  if tom_hw_live && command -v systemctl >/dev/null 2>&1; then
    systemctl disable "$@" 2>/dev/null || true
  fi
}

# Mask services: live systemctl or target-rooted /dev/null symlink.
tom_hw_service_mask() {
  local svc
  if tom_hw_live && command -v systemctl >/dev/null 2>&1; then
    systemctl mask "$@" 2>/dev/null || true
    return 0
  fi
  if [[ -n ${TOM_TARGET_ROOT:-} ]]; then
    for svc in "$@"; do
      mkdir -p "$TOM_TARGET_ROOT/etc/systemd/system" || return 1
      ln -sfn /dev/null "$TOM_TARGET_ROOT/etc/systemd/system/$svc" || return 1
    done
  fi
}

# Start a service right away during image first boot, only on live systems.
tom_hw_service_start() {
  local service=$1
  if tom_hw_live && command -v systemctl >/dev/null 2>&1; then
    systemctl start --no-block "$service" || true
  fi
}

# Run modprobe only on a live system.
tom_hw_modprobe() {
  if tom_hw_live && command -v modprobe >/dev/null 2>&1; then
    modprobe "$@"
  else
    return 0
  fi
}

# Trigger udev only on a live system with a writable /run/udev.
tom_hw_udev_ready() {
  tom_hw_live && [[ -d /run/udev ]] && command -v udevadm >/dev/null 2>&1
}

# Compare version strings (dotted numeric + optional -pkgrel) with >= semantics.
tom_hw_version_ge() {
  local have=$1 want=$2
  awk -v have="$have" -v want="$want" 'BEGIN {
    split(have, hrel, "-"); split(want, wrel, "-");
    nh = split(hrel[1], hp, "."); nw = split(wrel[1], wp, ".");
    for (i = 1; i <= nh || i <= nw; i++) {
      a = (i <= nh ? hp[i] : 0) + 0;
      b = (i <= nw ? wp[i] : 0) + 0;
      if (a > b) exit 0;
      if (a < b) exit 1;
    }
    a = (hrel[2] == "" ? 0 : hrel[2]) + 0;
    b = (wrel[2] == "" ? 0 : wrel[2]) + 0;
    exit !(a >= b);
  }'
}

tom_hw_in_chroot() {
  if tom_hw_live && command -v systemd-detect-virt >/dev/null 2>&1; then
    systemd-detect-virt --chroot -q 2>/dev/null
  else
    return 1
  fi
}

tom_hw_daemon_reload() {
  if tom_hw_live && command -v systemctl >/dev/null 2>&1; then
    systemctl daemon-reload || true
  fi
}

tom_hw_service_try_restart() {
  local service=$1
  if tom_hw_live && command -v systemctl >/dev/null 2>&1; then
    systemctl try-restart "$service" || true
  fi
}

tom_hw_service_stop() {
  local service=$1
  if tom_hw_live && command -v systemctl >/dev/null 2>&1; then
    systemctl stop "$service" 2>/dev/null || true
  fi
}

# Set BlueZ device privacy in the target /etc/bluetooth/main.conf when no
# explicit Privacy setting exists. Leaves paired devices untouched.
tom_hw_apply_bluetooth_privacy() {
  local conf current updated staged target
  conf=$(tom_hw_env_path TOM_BLUETOOTH_CONF "$(tom_target_path /etc/bluetooth/main.conf)")
  [[ -f $conf ]] || {
    echo "No $conf to configure; skipping Bluetooth privacy."
    return 0
  }
  current=$(awk '
    /^[[:space:]]*\[/ { section = $0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", section) }
    section == "[General]" && /^[[:space:]]*Privacy[[:space:]]*=/ {
      value = $0
      sub(/^[^=]*=[[:space:]]*/, "", value)
      sub(/[[:space:]]+$/, "", value)
    }
    END { print value }
  ' "$conf")
  if [[ -n $current ]]; then
    echo "Bluetooth privacy is already set ($current); leaving it."
    return 0
  fi
  updated=$(awk '
    /^[[:space:]]*\[/ { section = $0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", section) }
    section == "[General]" && /^[[:space:]]*Privacy[[:space:]]*=/ { next }
    { print }
    section == "[General]" && !added && /^[[:space:]]*\[/ {
      print "Privacy = device"
      added = 1
    }
    END { if (!added) printf "\n[General]\nPrivacy = device\n" }
  ' "$conf")
  target=$(readlink -f "$conf" 2>/dev/null || printf '%s' "$conf")
  staged=$(mktemp "$(dirname -- "$target")/.main.conf.XXXXXX") || return 1
  printf '%s\n' "$updated" >"$staged" || {
    rm -f "$staged"
    return 1
  }
  chmod 0644 "$staged"
  mv -f "$staged" "$target"
  echo "Enabling Bluetooth device privacy."
}

# Derive and persist the Wi-Fi regulatory domain from the target time zone.
tom_hw_apply_wifi_country() {
  local persist_only=${1:-} tz_link timezone country zone_tab conf marker setting tmp
  tz_link=$(tom_hw_env_path TOM_LOCALTIME "$(tom_target_path /etc/localtime)")
  timezone=$(readlink "$tz_link" 2>/dev/null) || return 0
  timezone=${timezone#*/usr/share/zoneinfo/}
  [[ $timezone != "UTC" && $timezone != Etc/* && -n $timezone ]] || return 0
  zone_tab=$(tom_hw_env_path TOM_ZONE_TAB /usr/share/zoneinfo/zone.tab)
  [[ -r $zone_tab ]] || return 0
  country=$(awk -v zone="$timezone" '$3 == zone { print $1; exit }' "$zone_tab")
  [[ $country =~ ^[A-Z]{2}$ ]] || return 0
  conf=$(tom_hw_env_path TOM_WIRELESS_REGDOM_CONF "$(tom_target_path /etc/conf.d/wireless-regdom)")
  marker='# Tom time zone'
  setting="WIRELESS_REGDOM=\"$country\""
  mkdir -p "$(dirname -- "$conf")"
  tmp=$(mktemp "$(dirname -- "$conf")/.wireless-regdom.XXXXXX") || return 1
  if [[ -f $conf ]] && grep -qsFx "$marker" "$conf"; then
    awk -v marker="$marker" -v setting="$setting" '
      found && !done { print setting; done = 1; found = 0; next }
      $0 == marker { print; found = 1; next }
      { print }
    ' "$conf" >"$tmp"
  elif [[ -s $conf ]]; then
    {
      printf '%s\n%s\n' "$marker" "$setting"
      cat "$conf"
    } >"$tmp"
  else
    printf '%s\n%s\n' "$marker" "$setting" >"$tmp"
  fi
  chmod 0644 "$tmp"
  mv -f "$tmp" "$conf"
  if [[ $persist_only != "--persist-only" ]] && tom_hw_live && command -v set-wireless-regdom >/dev/null 2>&1; then
    set-wireless-regdom || true
  fi
}

# Set the default top-row keyboard mode (mediakeys or fnkeys) through modprobe.
tom_hw_device_keyboard_toprow() {
  local state="" arg modprobe_dir conf fnmode fnlock first second
  for arg in "$@"; do
    case $arg in
      mediakeys | fnkeys) state=$arg ;;
      --no-rebuild) ;;
      *) echo "Usage: tom_hw_device_keyboard_toprow [mediakeys|fnkeys]" >&2; return 1 ;;
    esac
  done
  if tom-hw-aarch64-apple; then
    echo "On Apple Silicon the platform package owns the keyboard mode." >&2
    return 1
  fi
  modprobe_dir=$(tom_hw_env_path TOM_MODPROBE_DIR "$(tom_target_path /etc/modprobe.d)")
  conf="$modprobe_dir/tom-toprow.conf"
  if [[ -z $state ]]; then
    if [[ -f $conf ]] && grep -qx 'options hid_asus fnlock_default=1' "$conf"; then
      echo fnkeys
    elif [[ -f $conf ]] && grep -qx 'options hid_asus fnlock_default=0' "$conf"; then
      echo mediakeys
    else
      echo unset
    fi
    return 0
  fi
  if [[ $state == fnkeys ]]; then
    fnmode=2 fnlock=1 first="F1-F12" second="the media keys"
  else
    fnmode=1 fnlock=0 first="the media keys" second="F1-F12"
  fi
  mkdir -p "$modprobe_dir"
  printf '# Written by tom: top row sends %s by default; Fn gives %s.\noptions hid_apple fnmode=%s\noptions hid_asus fnlock_default=%s\noptions asus_wmi fnlock_default=%s\n' \
    "$first" "$second" "$fnmode" "$fnlock" "$fnlock" | tom_hw_write_file "$conf"
}

# Let an integrated AMD or Intel GPU map all RAM but 8 GiB from the next boot.
tom_hw_apply_gpu_memory() {
  local pci_devices_path meminfo reserve_kib device class vendor driver_name mem_total_kib
  local page_kib pages cmdline_old unified=0
  pci_devices_path=$(tom_hw_env_path TOM_PCI_DEVICES_PATH "$(tom_hw_sys_path bus/pci/devices)")
  meminfo=$(tom_hw_env_path TOM_MEMINFO "$(tom_hw_proc_path meminfo)")
  reserve_kib=$(( 8 * 1024 * 1024 ))
  [[ -r $meminfo ]] || return 0
  mem_total_kib=$(awk '$1 == "MemTotal:" { print $2; exit }' "$meminfo")
  [[ $mem_total_kib =~ ^[0-9]+$ ]] || return 0

  shopt -s nullglob
  for device in "$pci_devices_path"/*; do
    [[ -r $device/class && -r $device/vendor ]] || continue
    class=$(<"$device/class")
    [[ $class == 0x03* ]] || continue
    vendor=$(<"$device/vendor")
    if [[ $vendor == "0x1002" ]]; then
      local is_apu=0 label
      for label in "$device"/hwmon/hwmon*/in1_label; do
        if [[ -r $label && $(<"$label") == "vddnb" ]]; then
          is_apu=1
          break
        fi
      done
      if (( ! is_apu )); then
        shopt -u nullglob
        return 0
      fi
      unified=1
    elif [[ $vendor == "0x8086" && ${device##*/} == "0000:00:02.0" ]]; then
      driver_name=""
      if [[ -L $device/driver ]]; then
        driver_name=$(readlink -f "$device/driver" 2>/dev/null || true)
        driver_name=${driver_name##*/}
      fi
      if [[ $driver_name == "xe" ]]; then
        unified=1
      fi
    fi
  done
  shopt -u nullglob
  (( unified )) || return 0

  local page_bytes
  page_bytes=$(tom_hw_env_path TOM_PAGE_SIZE "$(getconf PAGESIZE)")
  page_kib=$(( page_bytes / 1024 ))
  pages=$(( (mem_total_kib - reserve_kib) / page_kib ))
  if (( pages <= mem_total_kib / 2 / page_kib )); then
    return 0
  fi
  cmdline_old=$(tom_hw_boot_cmdline get amd-gpu-memory || true)
  if [[ $cmdline_old == "ttm.pages_limit=$pages" ]]; then
    echo "The GPU can already map $(( pages * page_kib / 1024 / 1024 )) GiB"
  else
    tom_hw_boot_cmdline set amd-gpu-memory "ttm.pages_limit=$pages"
    echo "Letting the GPU map $(( pages * page_kib / 1024 / 1024 )) GiB from the next boot"
  fi
}

# Shrink the NVIDIA N1x firmware's GPU memory reservation to 4 GiB.
tom_hw_apply_n1x_gpu_memory() {
  local var bytes matched layout tmp current new
  tom-hw-aarch64-n1x || return 0
  var="${TOM_EFIVARS:-$(tom_hw_sys_path firmware/efi/efivars)}/EXPOSED_DISP_FRM-4b086294-0740-4f71-a7b5-85a329c7ec5f"
  if [[ ! -f $var ]]; then
    echo "Error: the N1x firmware has no EXPOSED_DISP_FRM variable to size its GPU memory with" >&2
    return 1
  fi
  bytes=$(od -An -v -tx1 "$var" | tr '\n' ' ')
  # shellcheck disable=SC2086
  set -- $bytes
  if (( $# != 25 )); then
    echo "Error: EXPOSED_DISP_FRM holds an unexpected layout; leaving it alone" >&2
    return 1
  fi
  local all=("$@")
  matched=""
  local layouts=(
    "00 00 00 20 00 00 00 00 00 00 00 00 01 00 00 00"
    "00 00 00 40 00 00 00 00 00 00 00 00 01 00 00 00"
  )
  local i got
  for layout in "${layouts[@]}"; do
    got=""
    for ((i = 8; i < 24; i++)); do
      got+="${got:+ }${all[$i]}"
    done
    if [[ $got == "$layout" ]]; then
      matched=$layout
      break
    fi
  done
  if [[ -z $matched ]]; then
    echo "Error: EXPOSED_DISP_FRM holds an unexpected layout; leaving it alone" >&2
    return 1
  fi
  local new_bytes=("${all[@]:0:4}" 00 10 00 00)
  local marker=()
  # shellcheck disable=SC2206
  marker=( $matched )
  new_bytes+=("${marker[@]}" 01)
  current=""
  new=""
  for ((i = 4; i < 25; i++)); do
    current+="${current:+ }${all[$i]}"
    new+="${new:+ }${new_bytes[$i]}"
  done
  if [[ $current == "$new" ]]; then
    echo "The N1x GPU memory reservation is already set to 4 GiB"
    return 0
  fi
  tmp=$(mktemp) || return 1
  # shellcheck disable=SC2059
  printf "$(printf '\\x%s' "${new_bytes[@]}")" >"$tmp"
  if tom_hw_live && command -v chattr >/dev/null 2>&1; then
    chattr -i "$var" 2>/dev/null || true
    if ! cat "$tmp" >"$var"; then
      chattr +i "$var" 2>/dev/null || true
      rm -f "$tmp"
      echo "Error: the firmware refused the new EXPOSED_DISP_FRM" >&2
      return 1
    fi
    chattr +i "$var" 2>/dev/null || true
  else
    cat "$tmp" >"$var" || {
      rm -f "$tmp"
      return 1
    }
  fi
  if ! cmp -s "$tmp" "$var"; then
    rm -f "$tmp"
    echo "Error: EXPOSED_DISP_FRM did not keep the new value" >&2
    return 1
  fi
  rm -f "$tmp"
  echo "Set the N1x GPU memory reservation to 4 GiB; it takes effect at the next boot"
}

# Print the modules that start the N1x GPU in load order, or fail if a required
# carveout module is missing on Surface Laptop Ultra firmware.
tom_hw_n1x_gpu_modules() {
  local modules="nvidia nvidia_modeset nvidia_uvm nvidia_drm" kernels pkgbase root found=0
  if tom-hw-match "Surface Laptop Ultra"; then
    kernels=$(tom_hw_env_path TOM_KERNEL_MODULES_DIR "$(tom_target_path /usr/lib/modules)")
    shopt -s nullglob
    for pkgbase in "$kernels"/*/pkgbase; do
      [[ -f $pkgbase ]] || continue
      [[ $(<"$pkgbase") == "linux-tom" ]] || continue
      found=1
      root=${pkgbase%/pkgbase}
      if [[ -z $(find "$root" -type f \( -name 'n1x_carveout_memmap.ko' -o -name 'n1x_carveout_memmap.ko.zst' -o -name 'n1x_carveout_memmap.ko.xz' -o -name 'n1x_carveout_memmap.ko.gz' \) -print -quit 2>/dev/null) ]]; then
        shopt -u nullglob
        echo "n1x_carveout_memmap isn't built for $root" >&2
        return 1
      fi
    done
    shopt -u nullglob
    (( found )) || {
      echo "No linux-tom module tree found" >&2
      return 1
    }
    modules="n1x_carveout_memmap $modules"
  fi
  printf '%s\n' "$modules"
}

# List the kernel's Snapdragon device trees in the managed UKI config block.
tom_hw_update_qualcomm_device_trees() {
  local install=0 uki_config managed_begin managed_end dtb_root dtb_dir kernel_dtb_dir own_dtb
  local dtbs=() dtb running_compatible uki_tmp uki_stub_line stub written
  [[ ${1:-} == "--install" ]] && install=1
  if (( ! install )) && [[ -n ${HOOK_CALLER:-} && $HOOK_CALLER != "limine-mkinitcpio-install" && $HOOK_CALLER != "tom-boot-rebuild" ]]; then
    return 0
  fi
  managed_begin="# BEGIN TOM QUALCOMM DEVICE TREES"
  managed_end="# END TOM QUALCOMM DEVICE TREES"
  uki_config=$(tom_hw_env_path TOM_QUALCOMM_UKI_CONFIG "$(tom_target_path /etc/kernel/uki.conf)")
  stub=$(tom_hw_env_path TOM_QUALCOMM_UKI_STUB "$(tom_target_path /usr/lib/systemd-stub-tom/linuxaa64.efi.stub)")
  dtb_root=$(tom_hw_env_path TOM_QUALCOMM_DTB_ROOT "$(tom_target_path /boot/dtbs)")
  dtb_dir=""
  for kernel_dtb_dir in "$dtb_root/linux-tom/qcom" "$dtb_root"/linux-tom*/qcom; do
    if [[ -d $kernel_dtb_dir ]]; then
      dtb_dir=$kernel_dtb_dir
      break
    fi
  done
  [[ -n $dtb_dir ]] || dtb_dir="$dtb_root/qcom"
  dtb_dir=${TOM_QUALCOMM_DTB_DIR:-$dtb_dir}
  local pattern
  shopt -s nullglob
  for pattern in \
    "$dtb_dir"/x1*.dtb "$dtb_dir"/hamoa*.dtb "$dtb_dir"/purwa*.dtb \
    "$dtb_dir"/glymur*.dtb "$dtb_dir"/mahua*.dtb "$dtb_dir"/kalambo*.dtb \
    "$dtb_dir"/sc8280xp*.dtb "$dtb_dir"/sc8180x*.dtb "$dtb_dir"/sdm850*.dtb \
    "$dtb_dir"/msm8998-asus*.dtb "$dtb_dir"/msm8998-hp*.dtb "$dtb_dir"/msm8998-lenovo*.dtb \
    "$dtb_dir"/sc7180-acer*.dtb "$dtb_dir"/sc7180-apcsilmic*.dtb "$dtb_dir"/sc7180-ecs*.dtb \
    "$dtb_dir"/sc7180-lenovo*.dtb "$dtb_dir"/sc7180-samsung*.dtb "$dtb_dir"/sc7180-tcl*.dtb \
    "$dtb_dir"/sc7280-hp*.dtb "$dtb_dir"/sc7280-samsung*.dtb; do
    dtb=$pattern
    [[ -f $dtb ]] || continue
    [[ $dtb == *-el2.dtb ]] && continue
    dtbs+=("$dtb")
  done
  shopt -u nullglob
  own_dtb=""
  running_compatible="$(tom_hw_proc_path device-tree/compatible)"
  if (( ${#dtbs[@]} > 0 )) && [[ -s $running_compatible ]]; then
    own_dtb=$(python3 - "$running_compatible" "${dtbs[@]}" <<'INNER_PY'
import struct, sys
with open(sys.argv[1], "rb") as f:
    compat = f.read()
if not compat:
    raise SystemExit(0)
header = struct.pack(">II", 3, len(compat))
matches = []
for path in sys.argv[2:]:
    try:
        with open(path, "rb") as f:
            data = f.read()
    except OSError:
        continue
    pos = 0
    while True:
        idx = data.find(compat, pos)
        if idx == -1:
            break
        if idx >= 12 and data[idx - 12:idx - 4] == header:
            matches.append(path)
            break
        pos = idx + 1
if len(matches) == 1:
    print(matches[0])
INNER_PY
    )
  fi
  if (( ! install )) && ! grep -Fqx "$managed_begin" "$uki_config" 2>/dev/null; then
    return 0
  elif (( ${#dtbs[@]} == 0 )); then
    echo "No Windows-on-ARM device trees under $dtb_dir; the UKI gets no .dtbauto sections" >&2
    return 0
  fi
  mkdir -p "$(dirname -- "$uki_config")" || return 0
  uki_tmp=$(mktemp "${uki_config}.XXXXXX") || return 0
  written=1
  if [[ -f $uki_config ]]; then
    cp -p "$uki_config" "$uki_tmp" &&
      awk -v begin="$managed_begin" -v end="$managed_end" '
        $0 == begin { managed = 1; next }
        managed && $0 == end { managed = 0; next }
        !managed { print }
      ' "$uki_config" >"$uki_tmp" || written=0
  else
    chmod 0644 "$uki_tmp" || written=0
  fi
  uki_stub_line=""
  if [[ -f $stub ]]; then
    uki_stub_line="Stub=$stub"
  fi
  if (( written )) && [[ -n $own_dtb ]]; then
    {
      printf '%s\n' "$managed_begin" \
        "# Generated by Tom for Qualcomm Snapdragon devices." \
        "[UKI]"
      [[ -n $uki_stub_line ]] && printf '%s\n' "$uki_stub_line"
      printf 'DeviceTree=%s\nDeviceTreeAuto=%s\n%s\n' "$own_dtb" "${dtbs[*]}" "$managed_end"
    } >>"$uki_tmp" || written=0
  elif (( written )); then
    {
      printf '%s\n' "$managed_begin" \
        "# Generated by Tom for Qualcomm Snapdragon devices." \
        "[UKI]"
      [[ -n $uki_stub_line ]] && printf '%s\n' "$uki_stub_line"
      printf 'DeviceTreeAuto=%s\n%s\n' "${dtbs[*]}" "$managed_end"
    } >>"$uki_tmp" || written=0
  fi
  if (( ! written )); then
    rm -f "$uki_tmp"
    echo "Could not refresh the device tree list in $uki_config; it stays as it was" >&2
  elif [[ -f $uki_config ]] && cmp -s "$uki_tmp" "$uki_config"; then
    rm -f "$uki_tmp"
  elif mv -f "$uki_tmp" "$uki_config"; then
    tom_hw_boot_rebuild_request
    echo "Listed ${#dtbs[@]} device trees in $uki_config"
  else
    rm -f "$uki_tmp"
  fi
  return 0
}

# Dispatch a fixed platform lifecycle operation through bin/tom-lifecycle-dispatch.
# Generic platforms register no package, so this is a no-op there until platform
# packages install entrypoints under /usr/lib/tom/{apple,apple-boot}.
tom_hw_lifecycle_dispatch() {
  local op=${1:-} dispatcher=""
  [[ -n $op ]] || return 2
  if [[ -n ${TOM_ROOT:-} && -x $TOM_ROOT/bin/tom-lifecycle-dispatch ]]; then
    dispatcher="$TOM_ROOT/bin/tom-lifecycle-dispatch"
  elif command -v tom-lifecycle-dispatch >/dev/null 2>&1; then
    dispatcher=$(command -v tom-lifecycle-dispatch)
  else
    echo "Error: tom-lifecycle-dispatch not found" >&2
    return 1
  fi
  "$dispatcher" "$@"
}

# Runtime sleep drop-ins for the HP OmniBook X 14-kr1xxx (kernel gated).
tom_hw_apply_hp_omnibook_x14_kr1_sleep() {
  local sleep_conf_dir udev_rules_dir run_udev_dir pci_devices_dir running_kernel
  local sleep_conf udev_rules running_ver tmp_sleep tmp_rules dev
  (( $# == 0 )) || return 2
  tom_hw_in_chroot && return 0
  tom-hw-aarch64-qualcomm || return 0
  tom-hw-match-device-tree hp,omnibook-x14-kr1xxx || return 0
  sleep_conf_dir=${TOM_HP_OMNIBOOK_X14_KR1_RUNTIME_SLEEP_CONF_DIR:-"$(tom_target_path /run/systemd/sleep.conf.d)"}
  udev_rules_dir=${TOM_HP_OMNIBOOK_X14_KR1_RUNTIME_UDEV_RULES_DIR:-"$(tom_target_path /run/udev/rules.d)"}
  run_udev_dir=${TOM_HP_OMNIBOOK_X14_KR1_RUN_UDEV_DIR:-"$(tom_target_path /run/udev)"}
  pci_devices_dir=${TOM_HP_OMNIBOOK_X14_KR1_PCI_DEVICES_DIR:-"$(tom_hw_sys_path bus/pci/devices)"}
  running_kernel=${TOM_HP_OMNIBOOK_X14_KR1_RUNNING_KERNEL:-$(uname -r)}
  sleep_conf="$sleep_conf_dir/60-hp-omnibook-x14-kr1.conf"
  udev_rules="$udev_rules_dir/90-hp-omnibook-x14-kr1-sleep.rules"
  local eligible=0
  if [[ $running_kernel == *-tom ]]; then
    running_ver=${running_kernel%-tom}
    if [[ -n $running_ver ]] && tom_hw_version_ge "$running_ver" 7.3.6-23; then
      eligible=1
    fi
  fi
  if (( ! eligible )); then
    rm -f "$sleep_conf" "$udev_rules"
    return 0
  fi
  mkdir -p "$sleep_conf_dir" "$udev_rules_dir"
  tmp_sleep=$(mktemp "$sleep_conf_dir/.60-hp-omnibook-x14-kr1.conf.XXXXXX") || return 1
  cat >"$tmp_sleep" <<'CONF'
# HP OmniBook X 14-kr1xxx (8F46, Kalambo): suspend with s2idle, which reaches
# the SoC's APSS, CX, and DDR low-power states. PSCI SYSTEM_SUSPEND ("deep",
# the firmware default) resets the SoC on resume.
[Sleep]
MemorySleepMode=s2idle
CONF
  chmod 0644 "$tmp_sleep"
  mv -f "$tmp_sleep" "$sleep_conf"
  tmp_rules=$(mktemp "$udev_rules_dir/.90-hp-omnibook-x14-kr1-sleep.rules.XXXXXX") || return 1
  cat >"$tmp_rules" <<'RULES'
# Sleep wakeup configuration for the HP OmniBook X 14-kr1xxx
# (board 8F46, Snapdragon X2 Plus / Kalambo).
ATTR{[dmi/id]sys_vendor}=="HP", ATTR{[dmi/id]board_name}=="8F46", \
  ATTR{[dmi/id]product_name}=="HP OmniBook X Laptop 14-kr1*", \
  GOTO="hp_omnibook_x14_kr1_sleep_start"
GOTO="hp_omnibook_x14_kr1_sleep_end"
LABEL="hp_omnibook_x14_kr1_sleep_start"
ACTION=="add|bind|change", SUBSYSTEM=="pci", KERNEL=="0004:00:00.0|0004:01:00.0", \
  ATTR{power/wakeup}="disabled"
LABEL="hp_omnibook_x14_kr1_sleep_end"
RULES
  chmod 0644 "$tmp_rules"
  mv -f "$tmp_rules" "$udev_rules"
  if [[ -d $run_udev_dir ]] && tom_hw_live && command -v udevadm >/dev/null 2>&1; then
    udevadm control --reload >/dev/null 2>&1 || true
    for dev in 0004:00:00.0 0004:01:00.0; do
      if [[ -d $pci_devices_dir/$dev ]]; then
        udevadm trigger --action=change --sysname-match="$dev" --subsystem-match=pci >/dev/null 2>&1 || true
      fi
    done
  fi
}
