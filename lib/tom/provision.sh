#!/bin/bash
# Image-build deferred hardware provisioning helpers.
#
# Production paths are fixed under the live root:
#   /var/lib/tom/image/target          image build manifest (format=1, platform=, profile=)
#   /var/lib/tom/image/deferred-steps  hardware leaf queue for first boot
#   /etc/systemd/system/tom-provision-hardware.service + wants symlink
# For unprivileged fixture tests the target root prefix comes from
# TOM_IMAGE_ROOT, then TOM_TARGET_ROOT, then TOM_ROOT (when it is not the
# repository root). Root ignores test roots and always uses the live paths.

# shellcheck shell=bash

tom_provision_normalize_fixture_root() {
  local repo=$1
  (( EUID != 0 )) || return 0
  if [[ -n ${TOM_ROOT:-} && $TOM_ROOT != "$repo" ]]; then
    export TOM_TARGET_ROOT=${TOM_TARGET_ROOT:-$TOM_ROOT}
    export TOM_IMAGE_ROOT=${TOM_IMAGE_ROOT:-$TOM_ROOT}
  fi
  if [[ -n ${TOM_IMAGE_ROOT:-} && -z ${TOM_TARGET_ROOT:-} ]]; then
    export TOM_TARGET_ROOT=$TOM_IMAGE_ROOT
  fi
}

tom_image_root_prefix() {
  local repo=${1:-}
  if (( EUID == 0 )); then
    printf ''
  elif [[ -n ${TOM_IMAGE_ROOT:-} ]]; then
    printf '%s' "${TOM_IMAGE_ROOT%/}"
  elif [[ -n ${TOM_TARGET_ROOT:-} ]]; then
    printf '%s' "${TOM_TARGET_ROOT%/}"
  elif [[ -n ${TOM_ROOT:-} && $TOM_ROOT != "$repo" ]]; then
    printf '%s' "${TOM_ROOT%/}"
  else
    printf ''
  fi
}

tom_provision_init_paths() {
  local repo=${1:-}
  TOM_IMAGE_ROOT_PREFIX=$(tom_image_root_prefix "$repo")
  TOM_IMAGE_DIR="${TOM_IMAGE_ROOT_PREFIX}/var/lib/tom/image"
  TOM_IMAGE_MANIFEST="$TOM_IMAGE_DIR/target"
  TOM_IMAGE_QUEUE="$TOM_IMAGE_DIR/deferred-steps"
  TOM_IMAGE_SERVICE_UNIT="tom-provision-hardware.service"
  TOM_IMAGE_SYSTEMD_DIR="${TOM_IMAGE_ROOT_PREFIX}/etc/systemd/system"
}

tom_image_trusted() {
  local path=$1 owner mode
  [[ -e $path && ! -L $path ]] || return 1
  if stat -c '%u %a' -- "$path" >/dev/null 2>&1; then
    read -r owner mode < <(stat -c '%u %a' -- "$path") || return 1
  else
    read -r owner mode < <(stat -f '%u %Lp' -- "$path") || return 1
  fi
  [[ $owner =~ ^[0-9]+$ && $mode =~ ^[0-7]+$ ]] && (( owner == EUID && (8#$mode & 8#022) == 0 ))
}

tom_image_manifest_present() {
  [[ -e $TOM_IMAGE_MANIFEST || -L $TOM_IMAGE_MANIFEST ]]
}

tom_image_read_manifest() {
  local line key value format="" platform="" profile="desktop"

  if [[ ! -d $TOM_IMAGE_DIR || ! -f $TOM_IMAGE_MANIFEST ]] ||
    ! tom_image_trusted "$TOM_IMAGE_DIR" || ! tom_image_trusted "$TOM_IMAGE_MANIFEST"; then
    echo "Error: $TOM_IMAGE_MANIFEST is not a root-owned regular file" >&2
    return 1
  fi

  while IFS= read -r line || [[ -n $line ]]; do
    [[ -n $line && $line != \#* ]] || continue
    if [[ $line != *=* ]]; then
      echo "Error: $TOM_IMAGE_MANIFEST is malformed: $line" >&2
      return 1
    fi
    key=${line%%=*}
    value=${line#*=}
    case $key in
      format) format=$value ;;
      platform) platform=$value ;;
      profile) profile=$value ;;
    esac
  done <"$TOM_IMAGE_MANIFEST"

  if [[ $format != "1" ]]; then
    echo "Error: $TOM_IMAGE_MANIFEST is not format=1" >&2
    return 1
  fi
  case $platform in
    apple-silicon) platform=aarch64-apple ;;
    generic-aarch64) platform=aarch64 ;;
    generic) platform=x86 ;;
    qualcomm) platform=aarch64-qualcomm ;;
  esac
  case $platform in
    x86 | aarch64 | aarch64-apple | aarch64-qualcomm | aarch64-n1x | aarch64-gb10) ;;
    *)
      echo "Error: $TOM_IMAGE_MANIFEST names no known platform: ${platform:-none}" >&2
      return 1
      ;;
  esac
  case $profile in
    desktop | cloud) ;;
    *)
      echo "Error: $TOM_IMAGE_MANIFEST names no known profile: ${profile:-none}" >&2
      return 1
      ;;
  esac

  # shellcheck disable=SC2034 # consumed by callers after sourcing
  TOM_IMAGE_PLATFORM=$platform
  # shellcheck disable=SC2034 # consumed by callers after sourcing
  TOM_IMAGE_PROFILE=$profile
}

tom_image_queue_present() {
  [[ -e $TOM_IMAGE_QUEUE || -L $TOM_IMAGE_QUEUE ]]
}

tom_image_read_queue() {
  local line
  TOM_IMAGE_QUEUE_ITEMS=()
  tom_image_queue_present || return 0
  if [[ ! -f $TOM_IMAGE_QUEUE ]] || ! tom_image_trusted "$TOM_IMAGE_QUEUE"; then
    echo "Error: $TOM_IMAGE_QUEUE is not a root-owned regular file" >&2
    return 1
  fi
  while IFS= read -r line || [[ -n $line ]]; do
    [[ -n $line ]] && TOM_IMAGE_QUEUE_ITEMS+=("$line")
  done <"$TOM_IMAGE_QUEUE"
}

tom_image_write_queue() {
  local tmp
  mkdir -p "$TOM_IMAGE_DIR" || return 1
  tmp=$(mktemp "$TOM_IMAGE_DIR/.deferred-steps.XXXXXX") || return 1
  if (($#)); then
    printf '%s\n' "$@" >"$tmp" || { rm -f "$tmp"; return 1; }
  else
    : >"$tmp" || { rm -f "$tmp"; return 1; }
  fi
  chmod 0644 "$tmp" && mv -f "$tmp" "$TOM_IMAGE_QUEUE"
}

tom_image_arm_service() {
  local repo=$1 unit_src="$1/install/provisioning/$TOM_IMAGE_SERVICE_UNIT"
  local wants="$TOM_IMAGE_SYSTEMD_DIR/multi-user.target.wants"
  [[ -f $unit_src ]] || {
    echo "Error: missing service unit: $unit_src" >&2
    return 1
  }
  mkdir -p "$TOM_IMAGE_SYSTEMD_DIR" "$wants" || return 1
  cp "$unit_src" "$TOM_IMAGE_SYSTEMD_DIR/$TOM_IMAGE_SERVICE_UNIT" || return 1
  chmod 0644 "$TOM_IMAGE_SYSTEMD_DIR/$TOM_IMAGE_SERVICE_UNIT" || return 1
  ln -sfn "/etc/systemd/system/$TOM_IMAGE_SERVICE_UNIT" "$wants/$TOM_IMAGE_SERVICE_UNIT"
}

tom_image_disarm_service() {
  rm -f "$TOM_IMAGE_SYSTEMD_DIR/multi-user.target.wants/$TOM_IMAGE_SERVICE_UNIT"
}

tom_image_deferred_steps() {
  local repo=$1 leaves="$1/install/hardware/leaves.list" leaf
  if [[ ! -f $leaves ]]; then
    echo "Error: hardware leaf list not found: $leaves" >&2
    return 1
  fi
  while IFS= read -r leaf || [[ -n $leaf ]]; do
    leaf=$(printf '%s' "$leaf" | sed -e 's/[[:space:]]*#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    [[ -n $leaf ]] || continue
    case "$leaf" in
      *..* | /*)
        echo "Error: invalid hardware leaf in $leaves: $leaf" >&2
        return 1
        ;;
    esac
    printf 'install/hardware/%s\n' "$leaf"
  done <"$leaves"
}

# Run all hardware leaves with package and service requests deferred into the
# given files. Leaves only read hardware and write target-rooted config; the
# caller flushes packages/services afterwards.
tom_provision_collect_hardware_requests() {
  local pkg_queue=$1 service_queue=$2 repo=$3
  : >"$pkg_queue"
  : >"$service_queue"
  (
    export TOM_PKG_DEFER=1
    export TOM_PKG_QUEUE_FILE=$pkg_queue
    export TOM_SERVICE_QUEUE_FILE=$service_queue
    export PATH="$repo/bin:$PATH"
    bash "$repo/install/hardware/all.sh"
  )
}

tom_provision_unique_lines() {
  awk 'length($0) && !seen[$0]++'
}

tom_provision_flush_packages() {
  local queue=$1 installed package
  local to_install=()
  [[ -s $queue ]] || return 0
  installed=$(tom_backend_installed)
  while IFS= read -r package; do
    [[ -n $package ]] || continue
    if ! tom_lines_contains "$installed" "$package"; then
      to_install+=("$package")
    fi
  done < <(tom_provision_unique_lines <"$queue")
  (( ${#to_install[@]} > 0 )) || return 0
  tom_backend_install "$(printf '%s\n' "${to_install[@]}")" || return 1
  if [[ -n ${TOM_IMAGE_BOOT_REBUILD:-} ]]; then
    tom_boot_request_rebuild || true
  fi
}

tom_provision_flush_services() {
  local queue=$1 service
  [[ -s $queue ]] || return 0
  while IFS= read -r service; do
    [[ -n $service ]] || continue
    if ! tom_service_is_enabled "$service"; then
      tom_service_enable "$service" || return 1
    fi
  done < <(tom_provision_unique_lines <"$queue")
}


# Record the boot image inputs before deferred hardware steps run, so a step
# that changes mkinitcpio/modprobe/cmdline configuration or then fails still
# leaves a baseline that triggers the rebuild on the next run.
tom_provision_boot_baseline_record() {
  local repo=$1 baseline="$TOM_IMAGE_DIR/initramfs-inputs" checksum tmp
  [[ -f $baseline ]] && return 0
  checksum=$(tom_boot_inputs_checksum "$repo") || return 1
  mkdir -p "$TOM_IMAGE_DIR" || return 1
  tmp=$(mktemp "$TOM_IMAGE_DIR/.initramfs-inputs.XXXXXX") || return 1
  if printf '%s\n' "$checksum" >"$tmp" && chmod 0644 "$tmp" && mv -f "$tmp" "$baseline"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

tom_provision_boot_rebuild_needed() {
  local repo=$1 marker=${TOM_IMAGE_BOOT_REBUILD:-} baseline="$TOM_IMAGE_DIR/initramfs-inputs"
  local current recorded
  [[ -n $marker && -e $marker ]] && return 0
  [[ -f $baseline ]] || return 1
  current=$(tom_boot_inputs_checksum "$repo") || return 1
  recorded=$(tr -d '[:space:]' <"$baseline")
  [[ -n $recorded && $current != "$recorded" ]]
}
