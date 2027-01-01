#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Snapdragon X runs schedutil in every power profile, which ramps too slowly
# for bursty work; a utilisation clamp floor on the users' processes makes up
# for it. See bin/tom-powerprofiles-floor.

if tom-hw-aarch64-qualcomm; then
  tom_hw_install 644 "$TOM_HW_DEFAULTS_DIR/systemd/system/tom-powerprofiles-floor.service" \
    "$(tom_target_path /etc/systemd/system/tom-powerprofiles-floor.service)"
  tom_hw_service_enable tom-powerprofiles-floor.service

  # An image's first boot runs this after the boot's start jobs are queued, so
  # the newly enabled service would wait for the next boot. Only there, as in
  # install/hardware/bluetooth.sh.
  if [[ ${TOM_IMAGE_DEFERRED_HARDWARE:-} == "1" ]]; then
    tom_hw_service_start tom-powerprofiles-floor.service
  fi
fi
