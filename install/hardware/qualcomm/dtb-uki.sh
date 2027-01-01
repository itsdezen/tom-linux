#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Embed every Qualcomm device tree for systemd-stub to select from SMBIOS data,
# and the machine's own for it to fall back on.
# DeviceTreeAuto requires literal paths, so the list is written here and
# refreshed before every boot image build, when a kernel update can bring new
# or renamed trees.

if tom-hw-aarch64-qualcomm; then
  tom_hw_pkg_add systemd-ukify

  tom_hw_update_qualcomm_device_trees --install

  # limine runs pre.d's executables before it builds any boot image, the
  # kernel update's included. Root runs them, so the hook points at the
  # packaged command rather than a path under TOM_PATH a user may own.
  boot_hooks_dir=${TOM_QUALCOMM_BOOT_HOOKS_DIR:-$(tom_target_path /etc/boot/hooks/pre.d)}
  mkdir -p "$boot_hooks_dir"
  ln -sfn /usr/bin/tom-hw-update-qualcomm-device-trees "$boot_hooks_dir/20-tom-qualcomm-device-trees"
fi
