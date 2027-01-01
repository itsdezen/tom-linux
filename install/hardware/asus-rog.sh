#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

if tom-hw-asus-rog; then
  TOM_PKG_DEFER=1 tom_hw_pkg_add asusctl
fi
