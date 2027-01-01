#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# linux-firmware-marvell carries the firmware for Marvell network hardware:
# mwl8k/mwifiex/mwifiex PCIe and USB Wi-Fi, libertas and mwlwifi. It is not in
# the default linux-firmware split set and is already carried in the offline
# hardware candidate list, so selecting it costs no extra ISO bytes.
#
# Detect Marvell PCI network controllers (vendor 11ab, class 02) and Marvell
# USB network devices (vendor 11ab with network/CDC class 02 or 0a). x86
# Surface devices are kept as a fallback because their Marvell Wi-Fi may be
# exposed through a bridge without a plain 11ab PCI function; surface.sh keeps
# its own existing selection for them.
pci_marvell=0
if tom-hw-pci --class 02 '11ab:*'; then
  pci_marvell=1
fi

usb_marvell=0
usb_devices=$(tom_hw_env_path TOM_USB_DEVICES_PATH "$(tom_hw_sys_path bus/usb/devices)")
if [[ -d $usb_devices ]]; then
  for device in "$usb_devices"/*; do
    [[ -r $device/idVendor ]] || continue
    read -r vendor <"$device/idVendor"
    [[ $(tom_hw_lc "$vendor") == 11ab ]] || continue
    for class_file in "$device/bDeviceClass" "$device"/*/bInterfaceClass; do
      [[ -r $class_file ]] || continue
      read -r class <"$class_file"
      case "$(tom_hw_lc "$class")" in
        02 | 0a)
          usb_marvell=1
          break
          ;;
      esac
    done
    (( usb_marvell )) && break
  done
fi

if (( pci_marvell || usb_marvell )) || { tom-hw-surface && tom-hw-x86; }; then
  echo "Detected Marvell network hardware; installing linux-firmware-marvell"
  TOM_PKG_DEFER=1 tom_hw_pkg_add linux-firmware-marvell
fi
