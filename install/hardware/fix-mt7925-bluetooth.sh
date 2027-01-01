#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# MediaTek MT7925 / AMD RZ717 Wi-Fi 7 + Bluetooth combo cards can latch up
# their internal USB Bluetooth interface across warm reboots (descriptor read
# error -110, address error -62), leaving Bluetooth missing until a full EC
# power drain. Unloading btusb and btmtk on shutdown runs btmtk_usb_shutdown()
# so the adapter enumerates cleanly on the next boot.

if tom-hw-pci 14c3:7925 14c3:0717; then
  tom_hw_install 644 "$TOM_HW_DEFAULTS_DIR/systemd/system/tom-mt7925-bluetooth-shutdown.service" \
    "$(tom_target_path /etc/systemd/system/tom-mt7925-bluetooth-shutdown.service)"
  tom_hw_service_enable tom-mt7925-bluetooth-shutdown.service

  # An image's first boot runs this after the boot's start jobs are queued, so
  # arm the shutdown hook now rather than waiting for a second boot.
  if [[ ${TOM_IMAGE_DEFERRED_HARDWARE:-} == "1" ]]; then
    tom_hw_service_start tom-mt7925-bluetooth-shutdown.service
  fi
fi
