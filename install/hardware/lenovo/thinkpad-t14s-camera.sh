#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Desktop camera support for the Snapdragon ThinkPad T14s Gen 6 (21N1/21N2).
# Requires a kernel/device tree that already exposes the OV02C10 camera.

if tom-hw-aarch64-qualcomm && tom-hw-match '^21N[12]'; then
  # Pulls in libcamera and its software ISP IPA as dependencies.
  tom_hw_pkg_add pipewire-libcamera

  tom_hw_install 644 "$TOM_HW_DEFAULTS_DIR/udev/thinkpad-t14s-camera.rules" \
    "$(tom_target_path /etc/udev/rules.d/70-thinkpad-t14s-camera.rules)"
fi
