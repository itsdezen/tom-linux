#!/bin/bash
# Boot image (initramfs / UKI) rebuild helpers shared by deferred hardware
# provisioning, immediate apply and bin/tom-boot-rebuild.
#
# Production paths are fixed under /; unprivileged fixture tests use
# TOM_IMAGE_ROOT, TOM_TARGET_ROOT or a non-repository TOM_ROOT as a root prefix.
# Tool commands can be overridden for fixtures via TOM_LIMINE_MKINITCPIO,
# TOM_MKINITCPIO and TOM_UKIFY; root ignores those overrides.

# shellcheck shell=bash

# mkinitcpio and ukify may call tput. kmscon exports TERM=kmscon, which the
# installed root does not carry terminfo for; use linux unless colour is off.
tom_boot_safe_term() {
  [[ ${TERM:-} == dumb ]] || export TERM=linux
}

tom_boot_root_prefix() {
  local repo=${1:-}
  if (( EUID == 0 )); then
    printf ''
  elif [[ -n ${TOM_TARGET_ROOT:-} ]]; then
    printf '%s' "${TOM_TARGET_ROOT%/}"
  elif [[ -n ${TOM_IMAGE_ROOT:-} ]]; then
    printf '%s' "${TOM_IMAGE_ROOT%/}"
  elif [[ -n ${TOM_ROOT:-} && $TOM_ROOT != "$repo" ]]; then
    printf '%s' "${TOM_ROOT%/}"
  else
    printf ''
  fi
}

tom_boot_path() {
  local prefix rel=$2
  prefix=$(tom_boot_root_prefix "${1:-}")
  [[ $rel == /* ]] || rel="/$rel"
  printf '%s%s' "$prefix" "$rel"
}

tom_boot_tool_var_value() {
  local var=$1 override=""
  if (( EUID != 0 )); then
    override=${!var:-}
  fi
  printf '%s' "$override"
}

# Print the tool to run for a command, preferring a non-root fixture override.
tom_boot_tool() {
  local var=$1 default=$2 override
  override=$(tom_boot_tool_var_value "$var")
  if [[ -n $override ]]; then
    printf '%s' "$override"
  else
    command -v "$default" 2>/dev/null || printf '%s' "$default"
  fi
}

tom_boot_tool_available() {
  local tool=$1
  if [[ $tool == */* ]]; then
    [[ -x $tool ]]
  else
    command -v "$tool" >/dev/null 2>&1
  fi
}

# Resolve the boot image backend: limine, systemd-boot, initramfs, or none.
# Explicit TOM_BOOT_BACKEND values are honoured (and fail if their tool is
# missing); auto chooses Limine when its tool exists, systemd-boot when
# mkinitcpio + ukify/UKI config exist, plain initramfs with mkinitcpio, and on
# an unprivileged fixture with no tooling at all reports none so fixture runs
# do not need a boot tool. A live root without tooling fails clearly.
tom_boot_resolve_backend() {
  local repo=${1:-} requested=${TOM_BOOT_BACKEND:-auto}
  local limine_override mkinitcpio_override ukify_override
  local has_limine=0 has_mkinitcpio=0 has_ukify=0 uki_conf prefix

  limine_override=$(tom_boot_tool_var_value TOM_LIMINE_MKINITCPIO)
  mkinitcpio_override=$(tom_boot_tool_var_value TOM_MKINITCPIO)
  ukify_override=$(tom_boot_tool_var_value TOM_UKIFY)

  case "$requested" in
    limine | systemd-boot | initramfs | none)
      printf '%s' "$requested"
      return 0
      ;;
    auto) ;;
    *)
      echo "Error: unknown boot backend '$requested' (use auto, limine, systemd-boot, initramfs or none)" >&2
      return 1
      ;;
  esac

  if (( EUID != 0 )); then
    [[ -n $mkinitcpio_override ]] && has_mkinitcpio=1
    [[ -n $ukify_override ]] && has_ukify=1
  fi
  [[ -n $limine_override ]] && has_limine=1
  if tom_boot_tool_available limine-mkinitcpio; then
    has_limine=1
  fi
  if tom_boot_tool_available mkinitcpio; then
    has_mkinitcpio=1
  fi
  if tom_boot_tool_available ukify; then
    has_ukify=1
  fi

  if (( has_limine )); then
    printf 'limine'
    return 0
  fi
  if (( has_mkinitcpio )); then
    prefix=$(tom_boot_root_prefix "$repo")
    uki_conf=$prefix/etc/kernel/uki.conf
    if (( has_ukify )) && [[ -e $uki_conf || -n $ukify_override ]]; then
      printf 'systemd-boot'
    else
      printf 'initramfs'
    fi
    return 0
  fi
  if (( EUID == 0 )); then
    echo "Error: no boot image tooling found (limine-mkinitcpio or mkinitcpio)" >&2
    return 1
  fi
  printf 'none'
}

# Checksum the inputs that change what boot images contain: mkinitcpio config
# and drop-ins, module options, boot loader cmdline drop-ins and UKI config.
tom_boot_inputs_checksum() {
  local repo=${1:-} prefix file
  prefix=$(tom_boot_root_prefix "$repo")

  emit_boot_input() {
    [[ -e $1 && ! -d $1 ]] || return 0
    printf '%s\0' "${1#"$prefix"}"
    cat -- "$1" 2>/dev/null || true
    printf '\0'
  }

  {
    emit_boot_input "$prefix/etc/mkinitcpio.conf"
    for file in "$prefix"/etc/mkinitcpio.conf.d/*; do
      emit_boot_input "$file"
    done
    for file in "$prefix"/etc/modprobe.d/*; do
      emit_boot_input "$file"
    done
    for file in "$prefix"/usr/lib/modprobe.d/*; do
      emit_boot_input "$file"
    done
    emit_boot_input "$prefix/etc/default/limine"
    for file in "$prefix"/etc/limine-entry-tool.d/*; do
      emit_boot_input "$file"
    done
    emit_boot_input "$prefix/etc/kernel/cmdline"
    emit_boot_input "$prefix/var/lib/tom/boot/base-cmdline"
    for file in "$prefix"/etc/cmdline.d/*; do
      emit_boot_input "$file"
    done
    emit_boot_input "$prefix/etc/kernel/uki.conf"
    emit_boot_input "$prefix/etc/crypttab.initramfs"
  } | cksum | awk '{print $1 ":" $2}'
}

# Effective kernel cmdline: the base cmdline generated by tom-boot-chain
# (/var/lib/tom/boot/base-cmdline, falling back to /etc/kernel/cmdline) merged
# with hardware cmdline drop-ins (/etc/cmdline.d/*.conf and managed
# /etc/limine-entry-tool.d/*.conf default groups). Exact duplicate tokens are
# dropped while preserving first-seen order so UKI and Limine see the same
# hardware parameters.
tom_boot_effective_cmdline() {
  local repo=${1:-} prefix file line
  prefix=$(tom_boot_root_prefix "$repo")
  {
    if [[ -r $prefix/var/lib/tom/boot/base-cmdline ]]; then
      cat -- "$prefix/var/lib/tom/boot/base-cmdline"
      printf '\n'
    elif [[ -r $prefix/etc/kernel/cmdline ]]; then
      cat -- "$prefix/etc/kernel/cmdline"
      printf '\n'
    fi
    for file in "$prefix"/etc/cmdline.d/*.conf; do
      [[ -f $file && ! -L $file ]] || continue
      while IFS= read -r line || [[ -n $line ]]; do
        line=${line%%#*}
        [[ -n ${line//[[:space:]]/} ]] || continue
        printf '%s\n' "$line"
      done <"$file"
    done
    for file in "$prefix"/etc/limine-entry-tool.d/*.conf; do
      [[ -f $file && ! -L $file ]] || continue
      sed -n 's/^KERNEL_CMDLINE\[default\][+]*="[[:space:]]*\(.*\)"[[:space:]]*$/\1/p' "$file"
    done
  } | awk '{ for (i = 1; i <= NF; i++) if (!seen[$i]++) { printf "%s%s", (out ? " " : ""), $i; out = 1 } } END { if (out) print "" }'
}

tom_boot_request_rebuild() {
  local marker=${1:-${TOM_IMAGE_BOOT_REBUILD:-}}
  [[ -n $marker ]] || return 0
  mkdir -p "$(dirname -- "$marker")" 2>/dev/null || return 1
  : >"$marker"
}

tom_boot_run_pre_hooks() {
  local repo=${1:-} prefix dir hook base status=0
  prefix=$(tom_boot_root_prefix "$repo")
  dir=${TOM_BOOT_HOOKS_DIR:-$prefix/etc/boot/hooks/pre.d}
  dir=${dir%/}
  [[ -d $dir ]] || return 0
  for hook in "$dir"/*; do
    [[ -f $hook && -x $hook ]] || continue
    base=${hook##*/}
    [[ $base != *.disabled ]] || continue
    case "$base" in
      limine-*) continue ;;
    esac
    status=0
    HOOK_CALLER=tom-boot-rebuild "$hook" || status=$?
    if (( status >= 100 )); then
      echo "Error: boot hook $hook failed ($status); not building boot images" >&2
      return 1
    fi
  done
  return 0
}

# Bring presets, boot entries and the kernel cmdline in line with the installed
# kernels and hardware drop-ins (--refresh), or verify the new images and make
# them the default (--finalize). Roots without tom-boot-chain state are skipped.
tom_boot_update_chain() {
  local repo=${1:-} action=$2 prefix lib
  prefix=$(tom_boot_root_prefix "$repo")
  [[ -f $prefix/var/lib/tom/boot-chain.json ]] || return 0
  lib=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
  python3 "$lib/boot_chain.py" --root "${prefix:-/}" "$action"
}

tom_boot_run_limine() {
  local tool log status=0
  tool=$(tom_boot_tool TOM_LIMINE_MKINITCPIO limine-mkinitcpio)
  if ! tom_boot_tool_available "$tool"; then
    echo "Error: limine-mkinitcpio was not found in PATH" >&2
    return 1
  fi
  log=$(mktemp "${TMPDIR:-/tmp}/tom-boot-limine.XXXXXX") || return 1
  tom_boot_safe_term
  "$tool" >"$log" 2>&1 || status=$?
  cat "$log"
  if (( status != 0 )) || grep -q 'mkinitcpio failed for kernel' "$log"; then
    rm -f "$log"
    echo "Error: limine-mkinitcpio failed to rebuild boot images" >&2
    return 1
  fi
  rm -f "$log"
}

tom_boot_run_mkinitcpio() {
  local tool status=0
  tool=$(tom_boot_tool TOM_MKINITCPIO mkinitcpio)
  if ! tom_boot_tool_available "$tool"; then
    echo "Error: mkinitcpio was not found in PATH" >&2
    return 1
  fi
  tom_boot_safe_term
  "$tool" -P || status=$?
  if (( status != 0 )); then
    echo "Error: mkinitcpio -P failed to rebuild the initramfs" >&2
    return 1
  fi
}

tom_boot_run_systemd_boot() {
  local repo=${1:-} prefix modules_dir pkgbase_file pkgbase kver vmlinuz initramfs output uki_conf
  local tool ukify status=0 built=0
  tom_boot_run_mkinitcpio || return 1
  ukify=$(tom_boot_tool TOM_UKIFY ukify)
  if ! tom_boot_tool_available "$ukify"; then
    echo "Error: ukify was not found in PATH" >&2
    return 1
  fi
  prefix=$(tom_boot_root_prefix "$repo")
  modules_dir=${TOM_BOOT_MODULES_DIR:-$prefix/usr/lib/modules}
  uki_conf=$prefix/etc/kernel/uki.conf
  for pkgbase_file in "$modules_dir"/*/pkgbase; do
    [[ -r $pkgbase_file ]] || continue
    pkgbase=$(<"$pkgbase_file")
    [[ -n $pkgbase ]] || continue
    kver=${pkgbase_file%/pkgbase}
    kver=${kver##*/}
    vmlinuz=$modules_dir/$kver/vmlinuz
    initramfs=$prefix/boot/initramfs-$pkgbase.img
    output=$prefix/boot/EFI/Linux/tom-$pkgbase-$kver.efi
    mkdir -p "$(dirname -- "$output")" || return 1
    local args=(build --linux="$vmlinuz" --initrd="$initramfs" --output="$output" --uname="$kver")
    if [[ -r $uki_conf ]]; then
      args+=(--config="$uki_conf")
    fi
    local effective_cmdline
    effective_cmdline=$(tom_boot_effective_cmdline "$repo")
    if [[ -n $effective_cmdline ]]; then
      args+=(--cmdline="$effective_cmdline")
    fi
    status=0
    tom_boot_safe_term
    "$ukify" "${args[@]}" || status=$?
    if (( status != 0 )); then
      echo "Error: ukify failed to build $output" >&2
      return 1
    fi
    built=1
  done
  (( built )) || echo "No installed kernels found to build UKIs for"
}

# Run the configured boot image rebuild. --dry-run prints the resolved backend
# and checksum without running tools or writing files.
tom_boot_rebuild_run() {
  local repo=${1:-}
  shift || true
  local dry_run=0 force=0 arg backend

  for arg in "$@"; do
    case "$arg" in
      --dry-run | -n) dry_run=1 ;;
      --force) force=1 ;;
      *)
        echo "Usage: tom-boot-rebuild [--dry-run] [--force]" >&2
        return 2
        ;;
    esac
  done
  : "${force:=0}"

  backend=$(tom_boot_resolve_backend "$repo") || return 1
  local checksum
  checksum=$(tom_boot_inputs_checksum "$repo")

  if (( dry_run )); then
    echo "backend: $backend"
    echo "initramfs inputs: $checksum"
    case "$backend" in
      none) echo "would rebuild: no" ;;
      limine) echo "would rebuild: yes (limine-mkinitcpio)" ;;
      initramfs) echo "would rebuild: yes (mkinitcpio -P)" ;;
      systemd-boot) echo "would rebuild: yes (mkinitcpio -P + ukify)" ;;
    esac
    return 0
  fi

  if [[ $backend == none ]]; then
    echo "Boot image rebuild skipped: no boot tooling found"
    return 0
  fi

  echo "Rebuilding boot images (backend: $backend)"
  tom_boot_run_pre_hooks "$repo" || return 1
  tom_boot_update_chain "$repo" --refresh || return 1
  case "$backend" in
    limine)
      tom_boot_run_limine || return 1
      ;;
    initramfs)
      tom_boot_run_mkinitcpio || return 1
      ;;
    systemd-boot)
      tom_boot_run_systemd_boot "$repo" || return 1
      ;;
  esac
  tom_boot_update_chain "$repo" --finalize || return 1
  echo "Boot images rebuilt."
}
