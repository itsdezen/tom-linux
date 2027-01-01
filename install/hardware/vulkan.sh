#!/bin/bash
# Install Vulkan drivers matching detected GPU hardware.
# NVIDIA Vulkan is handled by nvidia.sh via nvidia-utils.

set -euo pipefail
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

# Mesa vulkan-intel (hasvk/anv) starts at Gen7 (Ivy Bridge). The pre-Gen7 Intel
# GPU IDs below are frozen since 2011; Cedarview shares 0x0be0/0x0be1/0x0be5
# with Ponte Vecchio (xe), so those three are skipped by bound gma500 driver.
has_intel_vulkan_gpu() (
  local pci_devices_path device vendor class driver dev_id
  pci_devices_path=$(tom_hw_env_path TOM_PCI_DEVICES_PATH "$(tom_hw_sys_path bus/pci/devices)")
  shopt -s nullglob
  for device in "$pci_devices_path"/*; do
    [[ -r $device/vendor && -r $device/device && -r $device/class ]] || continue
    vendor=$(tom_hw_lc "$(<"$device/vendor")")
    class=$(tom_hw_lc "$(<"$device/class")")
    [[ $vendor == "0x8086" && $class == 0x03* ]] || continue
    if [[ -L $device/driver ]] && driver=$(readlink "$device/driver" 2>/dev/null) && [[ ${driver##*/} == "gma500" ]]; then
      continue
    fi
    dev_id=$(tom_hw_lc "$(<"$device/device")")
    dev_id=${dev_id#0x}
    case $dev_id in
      7800 | 1240 | 7121 | 7123 | 7125 | 7126 | 7128 | 712a | 1132 | \
      3577 | 2562 | 3582 | 358e | 2572 | \
      2582 | 258a | 2592 | 2772 | 2776 | 2782 | 2792 | 27a2 | 27a6 | 27ae | \
      29b2 | 29b3 | 29c2 | 29c3 | 29d2 | 29d3 | a001 | a002 | a011 | a012 | \
      2972 | 2973 | 2982 | 2983 | 2992 | 2993 | 29a2 | 29a3 | 2a02 | 2a03 | 2a12 | 2a13 | \
      2a42 | 2a43 | 2e02 | 2e03 | 2e12 | 2e13 | 2e22 | 2e23 | 2e32 | 2e33 | 2e42 | 2e43 | 2e92 | 2e93 | \
      0042 | 0046 | 004a | \
      0102 | 0106 | 010a | 0112 | 0116 | 0122 | 0126 | \
      0be[2346-9a-f] | 8108 | 8109 | 2e5b | 080d | 08cf | 410[0-9a-f] | 8182)
        continue
        ;;
    esac
    return 0
  done
  return 1
)

packages=()

if has_intel_vulkan_gpu; then
  packages+=(vulkan-intel)
fi

if tom-hw-pci --class 03 1002:*; then
  packages+=(vulkan-radeon)
fi

if tom-hw-pci --class 03 106b:*; then
  packages+=(vulkan-asahi)
fi

# Adreno GPUs are platform devices, so lspci never sees them.
if tom-hw-aarch64-qualcomm; then
  packages+=(vulkan-freedreno)
fi

# Mali GPUs (panthor/panfrost) are platform or ACPI devices, not PCI devices.
if tom-hw-mali; then
  packages+=(vulkan-panfrost)
fi

if (( ${#packages[@]} > 0 )); then
  TOM_PKG_DEFER=1 tom_hw_pkg_add "${packages[@]}"
fi
