#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Front camera support for the ASUS Zenbook A14 X2 (UX3407NA, Snapdragon X2 Elite / Glymur).
#
# Installs asus-zenbook-a14-ux3407na-support for the system plumbing (v4l2loopback
# module config, dma_heap and IR emitter udev rules, and WirePlumber rules hiding
# raw CAMSS and IR nodes). The webcam relay and image tunings run in userland via
# tom-camera-tuning (applied at login by tom-camera-setup.service).

if tom-hw-aarch64-qualcomm && tom-hw-match-device-tree asus,zenbook-a14-ux3407na; then
  if [[ ${TOM_IMAGE_DEFERRED_HARDWARE:-} == "1" ]]; then
    tom_hw_pkg_add asus-zenbook-a14-ux3407na-support

    # An image's first boot runs this after boot loaded modules and finishes
    # without rebooting, so load v4l2loopback now for tom-camera-tuning.
    if tom_hw_pkg_present asus-zenbook-a14-ux3407na-support; then
      tom_hw_modprobe v4l2loopback || true
      udevadm control --reload-rules || true
      udevadm trigger --subsystem-match=dma_heap || true
    fi
  else
    TOM_PKG_DEFER=1 tom_hw_pkg_add asus-zenbook-a14-ux3407na-support
  fi
fi
