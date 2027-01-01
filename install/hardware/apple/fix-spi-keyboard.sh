#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

# Detect MacBook models that need SPI keyboard modules.
# Not every machine has a DMI product name, and under set -e an unguarded read
# of a missing one aborts the hardware pass.
product_name="$(cat "$(tom_hw_sys_path class/dmi/id/product_name)" 2>/dev/null || true)"
if [[ $product_name =~ MacBook[89],1|MacBook1[02],1|MacBookPro13,[123]|MacBookPro14,[123] ]]; then
  echo "Detected MacBook with SPI keyboard"

  tom_hw_pkg_add macbook12-spi-driver-dkms
  mkdir -p "$(tom_target_path /etc/mkinitcpio.conf.d)"
  if [[ $product_name == "MacBook8,1" ]]; then
    echo "MODULES+=(applespi spi_pxa2xx_platform spi_pxa2xx_pci)" | \
      tee "$(tom_target_path /etc/mkinitcpio.conf.d/macbook_spi_modules.conf)" >/dev/null
  else
    echo "MODULES+=(applespi intel_lpss_pci spi_pxa2xx_platform)" | \
      tee "$(tom_target_path /etc/mkinitcpio.conf.d/macbook_spi_modules.conf)" >/dev/null
  fi
fi
