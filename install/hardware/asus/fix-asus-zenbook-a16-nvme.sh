#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# NVMe link speed on the ASUS Zenbook A16 UX3607OA (Snapdragon X2 Elite).
#
# At PCIe Gen4 the link to the SSD corrupts under whole-machine load until the
# drive drops off the bus and the laptop resets. Gen3 holds under the same load
# and costs nothing measurable, since disk encryption caps throughput well below it.

if tom-hw-aarch64-qualcomm && tom-hw-match "UX3607OA"; then
  tom_hw_install 644 "$TOM_HW_DEFAULTS_DIR/systemd/system/tom-zenbook-a16-nvme-gen3.service" \
    "$(tom_target_path /etc/systemd/system/tom-zenbook-a16-nvme-gen3.service)"
  tom_hw_service_enable tom-zenbook-a16-nvme-gen3.service

  # An image's first boot runs this after the boot's start jobs are queued, so
  # cap the link now rather than waiting for a second boot.
  if [[ ${TOM_IMAGE_DEFERRED_HARDWARE:-} == "1" ]]; then
    tom_hw_service_start tom-zenbook-a16-nvme-gen3.service
  fi
fi
