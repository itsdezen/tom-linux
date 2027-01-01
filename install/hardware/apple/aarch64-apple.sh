#!/bin/bash
# Apple Silicon (Asahi Linux / m1n1) hardware support packages.
#
# The platform runtime and boot integration packages (tom-apple, tom-apple-boot)
# and their userspace pieces live in tom-aarch64-apple.packages. Kernel, initramfs,
# bootloader, firmware-extraction and device-daemon packages are hardware
# candidates selected here only on aarch64-apple machines.

set -euo pipefail
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

tom-hw-aarch64-apple || exit 0

packages=(
  linux-asahi
  linux-asahi-headers
  mkinitcpio-asahi
  uboot-asahi
  asahi-fwextract
  asahi-scripts
  asahi-audio
  asahi-btsync
  asahi-nvram
)

TOM_PKG_DEFER=1 tom_hw_pkg_add "${packages[@]}"
