#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Display power management on the ASUS Zenbook A14 X2 (UX3407NA, Snapdragon X2 Elite / Glymur).

limine_config_dir=${TOM_ZENBOOK_A14_UX3407NA_LIMINE_CONFIG_DIR:-$(tom_target_path /etc/limine-entry-tool.d)}

if tom-hw-aarch64-qualcomm && tom-hw-match-device-tree asus,zenbook-a14-ux3407na; then
  # Enable Panel Self Refresh (msm.psr_enabled=1) on the Samsung ATNA40CT06-0
  # 60 Hz OLED panel (DPCD 0x70 = 0x03, PSR2) so ae01000.display-controller
  # suspends on static screens.
  TOM_BOOT_LIMINE_DROPINS=$limine_config_dir tom_hw_boot_cmdline set zenbook-a14-ux3407na msm.psr_enabled=1
fi
