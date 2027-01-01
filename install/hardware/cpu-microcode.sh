#!/bin/bash
# Install the microcode updates of the detected processor. mkinitcpio puts them in
# front of the initramfs. A virtual machine cannot load microcode.

set -euo pipefail
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

if tom-hw-x86 && ! tom-hw-vm; then
  if tom-hw-intel; then
    TOM_PKG_DEFER=1 tom_hw_pkg_add intel-ucode
  elif tom-hw-amd; then
    TOM_PKG_DEFER=1 tom_hw_pkg_add amd-ucode
  fi
fi
