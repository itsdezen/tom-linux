#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Install MIPI camera support for Intel IPU7 hardware

if grep -q "OVTI08F4" "$(tom_hw_sys_path bus/acpi/devices)"/*/hid 2>/dev/null; then
  _ipu7_sole_linux_tom() {
    local found=0 pkgbase
    tom-hw-x86 && tom_hw_pkg_present linux-tom || return 1
    for pkgbase in "$(tom_target_path /usr/lib/modules)"/*/pkgbase; do
      [[ -f $pkgbase ]] || continue
      [[ $(<"$pkgbase") == "linux-tom" ]] || return 1
      found=1
    done
    (( found ))
  }

  if _ipu7_sole_linux_tom; then
    ipu7_pkg=linux-tom-ipu7
    v4l2_pkg=linux-tom-v4l2loopback
    tom_hw_pkg_present intel-ipu7-drivers-dkms && ipu7_pkg=intel-ipu7-drivers-dkms
    tom_hw_pkg_present v4l2loopback-dkms && v4l2_pkg=v4l2loopback-dkms
  else
    ipu7_pkg=intel-ipu7-drivers-dkms
    v4l2_pkg=v4l2loopback-dkms
  fi

  TOM_PKG_DEFER=1 tom_hw_pkg_add "$ipu7_pkg" "$v4l2_pkg" intel-ipu7-camera

  if [[ -z ${TOM_INSTALL_USER:-} ]]; then
    mkdir -p "$(tom_target_path /var/lib/tom/provisioning)"
    grep -qxF video "$(tom_target_path /var/lib/tom/provisioning/groups)" 2>/dev/null || echo video >>"$(tom_target_path /var/lib/tom/provisioning/groups)"
  fi
fi
