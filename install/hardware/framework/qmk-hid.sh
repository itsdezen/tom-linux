#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Allow unprivileged access to the Framework 16 keyboard for RGB control via qmk_hid.

if tom-hw-framework16; then
  mkdir -p "$(tom_target_path /etc/udev/rules.d)"
  if [[ ! -f "$(tom_target_path /etc/udev/rules.d/50-framework16-qmk-hid.rules)" ]]; then
    cp -f "$TOM_HW_DEFAULTS_DIR/udev/framework16-qmk-hid.rules" "$(tom_target_path /etc/udev/rules.d/50-framework16-qmk-hid.rules)"
  fi
fi
