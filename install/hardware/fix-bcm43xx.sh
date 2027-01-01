#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# Broadcom Wi-Fi chips that need the proprietary STA driver (wl):
# - BCM4360 family: 14e4:43a0 (dual-band), 14e4:43a1 (2.4 GHz),
#   14e4:43a2 (5 GHz), 14e4:4360
# - BCM4352 / BCM94352Z (Dell DW1560): 14e4:43b1 (dual-band),
#   14e4:43b2 (2.4 GHz), 14e4:43b3 (5 GHz)
# - BCM4331 (2012, early 2013 MacBooks): 14e4:4331
#
# Chips handled by the in-kernel brcmfmac (BCM4350 14e4:43a3, BCM43602
# 14e4:43ba/43bb/43bc/aa52, BCM4356 14e4:43ec, ...) and brcmsmac/b43
# (BCM4313 14e4:4727, BCM43224 14e4:0576/4353, BCM43225 14e4:4357, older
# 4311/4312/4321/4322/... chips) are deliberately not matched: they use the
# open drivers and base linux-firmware.
bcm_ids=(
  14e4:43a0
  14e4:43a1
  14e4:43a2
  14e4:4360
  14e4:43b1
  14e4:43b2
  14e4:43b3
  14e4:4331
)

if tom-hw-pci "${bcm_ids[@]}"; then
  if tom-hw-x86; then
    echo "Detected Broadcom Wi-Fi (BCM4360 / BCM4352 / BCM4331); installing broadcom-wl-dkms with matching linux-headers"
    # The unmodified official Arch package ships the wl source, Broadcom's
    # licence and /usr/lib/modprobe.d/broadcom-wl-dkms.conf, which blacklists
    # the conflicting in-kernel drivers. DKMS builds wl.ko at install time
    # against linux-headers. Load the result at boot without duplicating the
    # package's modprobe blacklist here.
    TOM_PKG_DEFER=1 tom_hw_pkg_add broadcom-wl-dkms linux-headers
    printf 'wl\n' | tom_hw_write_file "$(tom_target_path /etc/modules-load.d/tom-bcm43xx.conf)"
  else
    echo "Detected Broadcom Wi-Fi (BCM4360 / BCM4352 / BCM4331); broadcom-wl-dkms is x86_64-only, so no driver package is queued on this architecture"
  fi
fi
