#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Detect T2 MacBook models using PCI IDs
# Vendor: 106b (Apple), Device IDs: 1801 or 1802 (T2 Security Chip)
if tom-hw-pci 106b:1801 106b:1802; then
  echo "Detected MacBook with T2 chip. Installing support items..."

  # apple-bcm-firmware-fetcher reads its firmware off an on-disk macOS volume —
  # Wi-Fi firmware for T2 Macs is only legally obtainable from there. A
  # single-boot install that wiped macOS has no such volume, so the fetch comes
  # up empty; those machines need the firmware supplied from a macOS copy or a
  # downloaded recovery image instead.
  tom_hw_pkg_add \
    linux-t2 \
    linux-t2-headers \
    apple-t2-audio-config \
    apple-bcm-firmware-fetcher \
    t2fanrd

  # Enable T2 fan control
  tom_hw_service_enable t2fanrd.service

  mkdir -p "$(tom_target_path /etc/modules-load.d)"
  {
    echo "t2bce_vhci"
    echo "hci_bcm4377"
  } > "$(tom_target_path /etc/modules-load.d/t2.conf)"

  # linux-t2 7.1.4 replaced the apple-bce driver with t2bce; t2bce_vhci is the
  # virtual USB host controller the internal keyboard hangs off, and mkinitcpio
  # pulls t2bce_core/t2bce_dma in via module dependencies. Only linux-t2 ships
  # t2bce, so the '?' keeps linux-tom's initramfs building next to it.
  mkdir -p "$(tom_target_path /etc/mkinitcpio.conf.d)"
  echo "MODULES+=(t2bce_vhci? usbhid hid_apple hid_generic xhci_pci xhci_hcd)" > \
    "$(tom_target_path /etc/mkinitcpio.conf.d/apple-t2.conf)"

  tom_hw_boot_cmdline set t2-mac intel_iommu=on iommu=pt pm_async=off mem_sleep_default=deep

  # t2fanrd only reads sections for detected fans, so Fan2 is harmless on
  # single-fan models and required on dual-fan MacBooks. Use a linear 55-80 C
  # curve: the 60-85 C exponential curve let the Apple SMC assert BD PROCHOT (#21739).
  cat > "$(tom_target_path /etc/t2fand.conf)" <<'EOF'
[Fan1]
low_temp=55
high_temp=80
speed_curve=linear
always_full_speed=false

[Fan2]
low_temp=55
high_temp=80
speed_curve=linear
always_full_speed=false
EOF
fi
