#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# Expose the Elgato Cam Link 4K as a 16:9-only virtual camera.
# Browsers ask it for 640x480, which it fills by cropping, and the 4:3 frame
# then gets stretched into a 16:9 tile. The raw node is hidden from users and
# v4l2-relayd re-exposes it at 1280x720 under the same name.

if tom-hw-elgato-camlink-4k; then
  _camlink_sole_linux_tom() {
    local found=0 pkgbase
    tom_hw_pkg_present linux-tom || return 1
    for pkgbase in "$(tom_target_path /usr/lib/modules)"/*/pkgbase; do
      [[ -f $pkgbase ]] || continue
      [[ $(<"$pkgbase") == "linux-tom" ]] || return 1
      found=1
    done
    (( found ))
  }

  if _camlink_sole_linux_tom && ! tom_hw_pkg_present v4l2loopback-dkms; then
    v4l2_pkg=linux-tom-v4l2loopback
  else
    v4l2_pkg=v4l2loopback-dkms
  fi

  TOM_PKG_DEFER=1 tom_hw_pkg_add "$v4l2_pkg" v4l2loopback-utils v4l2-relayd

  tom_hw_install 644 "$TOM_HW_DEFAULTS_DIR/udev/elgato-camlink-4k.rules" "$(tom_target_path /etc/udev/rules.d/71-elgato-camlink-4k.rules)"
  tom_hw_install 644 "$TOM_HW_DEFAULTS_DIR/v4l2-relayd/camlink.conf" "$(tom_target_path /etc/v4l2-relayd.d/camlink.conf)"
  tom_hw_install 644 "$TOM_HW_DEFAULTS_DIR/systemd/system/camlink-4k-loopback.service" "$(tom_target_path /etc/systemd/system/camlink-4k-loopback.service)"
  tom_hw_install 644 "$TOM_HW_DEFAULTS_DIR/systemd/system/v4l2-relayd@camlink.service.d/camlink.conf" "$(tom_target_path /etc/systemd/system/v4l2-relayd@camlink.service.d/camlink.conf)"

  # The module's own default device would otherwise show up in browsers as
  # "Dummy video device" on machines without another relay.
  echo "options v4l2loopback exclusive_caps=1" | tee "$(tom_target_path /etc/modprobe.d/v4l2loopback-exclusive-caps.conf)" >/dev/null
fi
