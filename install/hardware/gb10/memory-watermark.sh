#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Superseded for new installs by install/hardware/low-memory.sh, which scales
# vm.watermark_scale_factor inversely with RAM for all >16 GiB machines (10 on
# >68 GiB, including GB10). Kept on disk for migrations/1795081497.sh and older
# queued image manifests.
#
# Tom keeps ~1.25% of memory free (vm.watermark_scale_factor=125 in
# 99-tom-sysctl.conf) so kswapd reclaims ahead of allocations. On a GB10's
# 128 GB that's ~3 GiB the kernel keeps evicting to hold free, out of memory
# the GPU shares: a local model loaded next to the desktop had 4.3 GiB more
# available at the kernel's default of 10, which DGX OS ships.
sysctl_dir=${TOM_SYSCTL_DIR:-$(tom_target_path /etc/sysctl.d)}

if tom-hw-aarch64-gb10; then
  mkdir -p "$sysctl_dir"
  # Named to sort after 99-tom-sysctl.conf, whose setting this overrides.
  cat >"$sysctl_dir/zz-tom-gb10-memory.conf" <<'CONF'
# GB10: keep the kernel's default free-memory watermark; see
# install/hardware/gb10/memory-watermark.sh.
vm.watermark_scale_factor=10
CONF

  # An image's first boot runs this after systemd-sysctl has applied Tom's
  # setting, and its migration is already marked done, so apply it now. Only
  # there, as in install/hardware/qualcomm/powerprofiles-floor.sh.
  if [[ ${TOM_IMAGE_DEFERRED_HARDWARE:-} == "1" ]]; then
    sysctl -q -p "$sysctl_dir/zz-tom-gb10-memory.conf" || true
  fi
fi
