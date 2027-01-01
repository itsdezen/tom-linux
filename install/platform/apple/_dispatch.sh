#!/bin/bash
# Apple Silicon runtime lifecycle operations for tom-lifecycle-dispatch.
# Sourced/installed at /usr/lib/tom/apple/ by tom-apple.

set -euo pipefail

dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
lib=$(cd -- "$dir/../lib" && pwd)/apple-platform.sh
# shellcheck source=install/platform/apple-common.sh
source "$lib"

op=${1:-}
shift || true
tom_apple_parse_root "$@" || exit 2
args=("${TOM_APPLE_ARGS[@]+"${TOM_APPLE_ARGS[@]}"}")
state=$(tom_apple_path /var/lib/tom/apple)

case "$op" in
  setup-system)
    ((${#args[@]} <= 1)) || tom_apple_usage setup-system
    mode=${args[0]:-install}
    if [[ $mode != "install" && $mode != "image-first-boot" ]]; then
      tom_apple_usage setup-system
    fi
    mkdir -p "$state"
    tom_apple_write_if_changed "$state/runtime.conf" \
      "format=1
platform=aarch64-apple
"
    if [[ $mode == "image-first-boot" ]]; then
      mkdir -p "$(tom_apple_path /var/lib/tom/image)"
      : >"$(tom_apple_path /var/lib/tom/image/boot-rebuild)"
    fi
    echo "tom-apple: setup-system complete"
    ;;

  setup-user)
    ((${#args[@]} == 0)) || tom_apple_usage setup-user
    ;;

  post-install | pre-remove)
    if ((${#args[@]} != 1)) || [[ -z ${args[0]:-} ]]; then
      tom_apple_usage "$op"
    fi
    ;;

  *)
    echo "Error: unknown Apple runtime operation: $op" >&2
    exit 2
    ;;
esac
