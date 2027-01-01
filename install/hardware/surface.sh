#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# The Marvell Wi-Fi firmware is for x86 Surfaces only; Snapdragon Surfaces use Qualcomm Wi-Fi.
if tom-hw-surface && tom-hw-x86; then
  TOM_PKG_DEFER=1 tom_hw_pkg_add linux-firmware-marvell
fi
