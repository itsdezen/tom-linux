#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Display power management on the Lenovo Yoga Slim 7 14Q8Y11 (83QR, Snapdragon X2 Plus / Kalambo).

limine_config_dir=${TOM_YOGA_SLIM7_14Q8Y11_LIMINE_CONFIG_DIR:-$(tom_target_path /etc/limine-entry-tool.d)}

if tom-hw-aarch64-qualcomm && tom-hw-match-device-tree lenovo,yoga-slim7x-gen11-kalambo; then
  # Enable Panel Self Refresh (msm.psr_enabled=1) on the Samsung ATNA40CT03-0
  # 60 Hz OLED panel (DPCD 0x70 = 0x03, PSR2) so ae01000.display-controller
  # suspends on static screens.
  TOM_BOOT_LIMINE_DROPINS=$limine_config_dir tom_hw_boot_cmdline set lenovo-yoga-slim-7-14q8y11 msm.psr_enabled=1
fi
