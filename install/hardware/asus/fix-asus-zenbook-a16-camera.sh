#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Front camera relay, tuning and picker cleanup for the ASUS Zenbook A16
# UX3607OA (Snapdragon X2 Elite).
#
# The OV02C10 RGB camera runs through libcamera's simple pipeline and software
# ISP, so apps that read V4L2 cameras only (Monologue, Qt Multimedia) need the
# v4l2-relayd loopback relay that asus-zenbook-a16-support sets up, along with
# sensor black-level tuning and WirePlumber rules to hide raw CAMSS and IR nodes.

if tom-hw-aarch64-qualcomm && tom-hw-match "UX3607OA"; then
  if [[ ${TOM_IMAGE_DEFERRED_HARDWARE:-} == "1" ]]; then
    tom_hw_pkg_add asus-zenbook-a16-support

    # An image's first boot runs this after boot queued its units and finishes
    # without rebooting, so load v4l2loopback and start the relay + guard now.
    if tom_hw_pkg_present asus-zenbook-a16-support; then
      tom_hw_modprobe v4l2loopback || true
      tom_hw_daemon_reload
      tom_hw_service_start v4l2-relayd@zenbook-a16.service
    fi
  else
    TOM_PKG_DEFER=1 tom_hw_pkg_add asus-zenbook-a16-support
  fi
fi
