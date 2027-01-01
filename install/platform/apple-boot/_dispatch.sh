#!/bin/bash
# Apple Silicon boot lifecycle operations for tom-lifecycle-dispatch.
# Sourced/installed at /usr/lib/tom/apple-boot/ by tom-apple-boot.

set -euo pipefail

dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
lib=$(cd -- "$dir/../lib" && pwd)/apple-platform.sh
# shellcheck source=install/platform/apple-common.sh
source "$lib"

op=${1:-}
shift || true
tom_apple_parse_root "$@" || exit 2
args=("${TOM_APPLE_ARGS[@]+"${TOM_APPLE_ARGS[@]}"}")
state=$(tom_apple_path /var/lib/tom/apple-boot)

case "$op" in
  setup-boot)
    ((${#args[@]} <= 1)) || tom_apple_usage setup-boot
    mode=${args[0]:-install}
    if [[ $mode != "install" && $mode != "image-first-boot" ]]; then
      tom_apple_usage setup-boot
    fi
    mkdir -p "$state"
    tom_apple_write_if_changed "$state/boot.conf" \
      "format=1
platform=aarch64-apple
boot_chain=m1n1-uboot-limine
boot_backend=limine
"
    if [[ $mode == "image-first-boot" ]]; then
      mkdir -p "$(tom_apple_path /var/lib/tom/image)"
      : >"$(tom_apple_path /var/lib/tom/image/boot-rebuild)"
    fi
    echo "tom-apple-boot: setup-boot complete (m1n1 -> U-Boot -> Limine)"
    ;;

  provision-prepare)
    ((${#args[@]} == 0)) || tom_apple_usage provision-prepare
    mkdir -p "$state"
    rm -rf -- "$state/staged-unlock" "$state/staged-unlock.d"
    ;;

  provision-commit)
    ((${#args[@]} == 0)) || tom_apple_usage provision-commit
    mkdir -p "$state"
    rm -rf -- "$state/staged-unlock" "$state/staged-unlock.d"
    rm -f -- "$state/boot-rebuild-request"
    tom_apple_request_rebuild
    echo "tom-apple-boot: provision-commit complete"
    ;;

  provision-verify)
    ((${#args[@]} == 0)) || tom_apple_usage provision-verify
    if [[ -e $state/staged-unlock || -e $state/staged-unlock.d ]]; then
      echo "Error: staged unlock remains in the Apple Silicon boot chain" >&2
      exit 1
    fi
    ;;

  reset-prepare)
    ((${#args[@]} == 0)) || tom_apple_usage reset-prepare
    mkdir -p "$state/reset"
    tom_apple_write_if_changed "$state/reset/prepared" "format=1
platform=aarch64-apple
"
    ;;

  reset-verify)
    ((${#args[@]} == 0)) || tom_apple_usage reset-verify
    entry=$state/reset/prepared
    if [[ ! -f $entry || -L $entry ]]; then
      echo "Error: factory reset has not been prepared" >&2
      exit 1
    fi
    ;;

  reset-commit)
    ((${#args[@]} == 0)) || tom_apple_usage reset-commit
    # The throwaway key arrives on stdin and is deliberately consumed without
    # being stored, logged or passed to another process.
    cat >/dev/null
    if [[ -f $state/reset/prepared && ! -L $state/reset/prepared ]]; then
      rm -rf -- "$state/reset"
      tom_apple_write_if_changed "$state/reset-committed" "format=1
platform=aarch64-apple
"
      tom_apple_request_rebuild
      echo "tom-apple-boot: reset-commit complete"
      exit 0
    fi
    if [[ -f $state/reset-committed && ! -L $state/reset-committed ]]; then
      exit 0
    fi
    echo "Error: factory reset has not been prepared" >&2
    exit 1
    ;;

  reset-rollback)
    ((${#args[@]} == 0)) || tom_apple_usage reset-rollback
    rm -rf -- "$state/reset"
    tom_apple_write_if_changed "$state/reset-rolled-back" "format=1
platform=aarch64-apple
"
    ;;

  update-verify)
    ((${#args[@]} == 0)) || tom_apple_usage update-verify
    boot_conf=$state/boot.conf
    if [[ ! -f $boot_conf || -L $boot_conf ]]; then
      echo "Error: Apple Silicon boot state is missing: $boot_conf" >&2
      exit 1
    fi
    if ! grep -qx 'format=1' "$boot_conf" ||
      ! grep -qx 'platform=aarch64-apple' "$boot_conf" ||
      ! grep -qx 'boot_backend=limine' "$boot_conf"; then
      echo "Error: Apple Silicon boot state is invalid: $boot_conf" >&2
      exit 1
    fi
    limine=$(tom_apple_path /boot/limine.conf)
    if [[ ! -f $limine || -L $limine || ! -s $limine ]]; then
      echo "Error: Limine boot configuration is missing: $limine" >&2
      exit 1
    fi
    echo "tom-apple-boot: update-verify complete"
    ;;

  update-takeover)
    if ! mkdir -p "$state"; then
      exit 1
    fi
    paths=()
    if ((${#args[@]} > 0)); then
      paths=("${args[@]}")
    else
      while IFS= read -r line || [[ -n $line ]]; do
        [[ -n $line ]] && paths+=("$line")
      done
    fi
    tmp=$(mktemp "$state/.takeover.XXXXXX") || exit 1
    : >"$tmp"
    for path in ${paths[@]+"${paths[@]}"}; do
      if [[ -z $path || $path != /* ]]; then
        rm -f "$tmp"
        echo "Error: takeover path must be absolute: ${path:-<empty>}" >&2
        exit 1
      fi
      case "/${path#/}/" in
        */../* | */./*)
          rm -f "$tmp"
          echo "Error: takeover path must not contain . or .. components: $path" >&2
          exit 1
          ;;
      esac
      printf '%s\n' "$path" >>"$tmp"
    done
    LC_ALL=C sort -u -o "$tmp" "$tmp"
    chmod 0644 "$tmp"
    mv -f -- "$tmp" "$state/takeover-paths"
    echo "tom-apple-boot: update-takeover approved"
    ;;

  luks-slots)
    record=0
    query_owner=0
    owner_set=0
    owner=""
    slots=()
    while ((${#args[@]} > 0)); do
      arg=${args[0]}
      args=("${args[@]:1}")
      case "$arg" in
        --record) record=1 ;;
        --owner)
          if ((record)) && ((${#args[@]} > 0)) && [[ ${args[0]} =~ ^[0-9]+$ ]]; then
            owner=${args[0]}
            owner_set=1
            args=("${args[@]:1}")
          else
            query_owner=1
          fi
          ;;
        --owner=*)
          owner=${arg#--owner=}
          owner_set=1
          ;;
        -*)
          echo "Error: unknown luks-slots argument: $arg" >&2
          exit 2
          ;;
        *)
          slots+=("$arg")
          ;;
      esac
    done
    if ((record)); then
      ((${#slots[@]} > 0)) || {
        echo "Error: luks-slots --record needs at least one slot" >&2
        exit 2
      }
      for slot in "${slots[@]}"; do
        if [[ ! $slot =~ ^[0-9]+$ ]] || ((slot > 31)); then
          echo "Error: invalid LUKS slot: $slot" >&2
          exit 2
        fi
      done
      mkdir -p "$state"
      printf '%s\n' "${slots[@]}" | LC_ALL=C sort -n -u >"$state/luks-slots"
      if ((owner_set)); then
        if [[ ! $owner =~ ^[0-9]+$ ]] || ((owner > 31)); then
          echo "Error: invalid owner LUKS slot: $owner" >&2
          exit 2
        fi
        if ! grep -qx -- "$owner" "$state/luks-slots"; then
          echo "Error: owner slot $owner is not among the recorded slots" >&2
          exit 2
        fi
        printf '%s\n' "$owner" >"$state/luks-owner"
      elif [[ -f $state/luks-owner ]] && ! grep -qx -- "$(<"$state/luks-owner")" "$state/luks-slots"; then
        rm -f "$state/luks-owner"
      fi
      exit 0
    fi
    if ((query_owner || owner_set)); then
      if [[ ! -f $state/luks-owner ]]; then
        exit 1
      fi
      cat "$state/luks-owner"
      exit 0
    fi
    if [[ -f $state/luks-slots ]]; then
      cat "$state/luks-slots"
    fi
    ;;

  *)
    echo "Error: unknown Apple boot operation: $op" >&2
    exit 2
    ;;
esac
