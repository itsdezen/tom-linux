#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Sleep and power management for the Lenovo Yoga Slim 7 14Q8Y11 (83QR,
# Snapdragon X2 Plus / Kalambo).
#
# Installs qualcomm-glymur-power (s2idle sleep, USB controller and PHY runtime
# PM, PCIe Wi-Fi wakeup policy, and the sleep hook that drops USB wakeups and
# soft-blocks Bluetooth across s2idle so the SoC reaches APSS, CXSD, AOSD and
# DDR collapse with clean Wi-Fi, Bluetooth and USB resume).
#
# Full sync_state() completion and reliable open-lid s2idle require
# linux-tom-dtbs >= 7.3-191 (disables unused pcie6, enables smb2370_l_e2
# for the 3rd USB-C port, and drops wakeup-event-action from switch-lid) both
# installed and booted on the running kernel.

dt_root=${TOM_YOGA_SLIM7_14Q8Y11_DT_ROOT:-$(tom_hw_sys_path firmware/devicetree/base)}

if tom-hw-aarch64-qualcomm && tom-hw-match-device-tree lenovo,yoga-slim7x-gen11-kalambo; then
  dtbs_ver=$(pacman -Q linux-tom-dtbs 2>/dev/null | awk '{print $2}') || dtbs_ver=""
  if [[ -n $dtbs_ver ]] && tom_hw_version_ge "$dtbs_ver" 7.3-191 &&
    [[ -d $dt_root/gpio-keys/switch-lid && ! -e $dt_root/gpio-keys/switch-lid/wakeup-event-action ]]; then
    TOM_PKG_DEFER=1 tom_hw_pkg_add qualcomm-glymur-power
  fi
fi
