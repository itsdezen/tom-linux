#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Broadcom 720p FaceTime HD (PCI 14e4:1570) on Intel Macs. There is no in-tree
# driver, and Apple's license forbids redistributing the camera firmware, so
# the fetcher downloads it from Apple on the Mac itself.
if tom-hw-facetimehd; then
  echo "Detected FaceTime HD camera"
  need_fetcher=0
  if ! tom_hw_pkg_present facetimehd-dkms &&
    ! tom_hw_pkg_present bcwc-pcie &&
    ! tom_hw_pkg_present bcwc-pcie-dkms; then
    tom_hw_pkg_add facetimehd-dkms
  fi
  if ! tom_hw_pkg_present facetimehd-firmware &&
    ! tom_hw_pkg_present bcwc-pcie-firmware; then
    tom_hw_pkg_add facetimehd-firmware-fetcher
    need_fetcher=1
  fi
  if (( need_fetcher )) || tom_hw_pkg_present facetimehd-firmware-fetcher; then
    tom_hw_service_enable facetimehd-firmware-fetcher.service
    if [[ ${TOM_IMAGE_DEFERRED_HARDWARE:-} == "1" ]]; then
      tom_hw_service_start facetimehd-firmware-fetcher.service
    fi
  fi
  # Whichever package provides the driver, it hangs hibernation, so every
  # hibernating sleep unit is guarded.
  for unit in systemd-hibernate systemd-hybrid-sleep systemd-suspend-then-hibernate; do
    tom_hw_install 644 "$TOM_HW_DEFAULTS_DIR/systemd/system/tom-facetimehd-hibernate.conf" \
      "$(tom_target_path "/etc/systemd/system/$unit.service.d/tom-facetimehd.conf")"
  done
  tom_hw_daemon_reload
fi
