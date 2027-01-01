#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

if tom-hw-dell-xps-haptic-touchpad; then
  TOM_PKG_DEFER=1 tom_hw_pkg_add dell-xps-touchpad-haptics
fi
