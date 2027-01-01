#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# Bluetooth Xbox controllers work out of the box when the Tom kernel ships
# xpadneo prebuilt and signed. Any other kernel keeps the DKMS package.
tom_hw_pkg_present xpadneo-dkms && exit 0
tom_hw_live || exit 0

kernel_pkgbases=$(pacman -Qqo "$(tom_target_path /usr/lib/modules)"/*/modules.builtin 2>/dev/null | sort -u || true)
[[ $kernel_pkgbases == "linux-tom" ]] || exit 0

while read -r pattern; do
  [[ $pattern == "linux-tom" || $pattern == "linux-tom"* ]] && exit 0
done < <(LC_ALL=C pacman-conf IgnorePkg 2>/dev/null || true)

TOM_PKG_DEFER=1 tom_hw_pkg_add linux-tom-xpadneo xpadneo
