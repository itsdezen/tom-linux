#!/bin/bash
# Install hardware video acceleration for Intel GPUs.
#
# Match by PCI ID, not the marketing name: Haswell often shows up as
# "4th Gen Core Processor Integrated Graphics Controller" with no "HD Graphics"
# in the string, so a name regex would install nothing. Hybrid Intel+NVIDIA
# laptops still encode on the iGPU that owns the display, so the Intel driver
# is required even when an NVIDIA VAAPI package is also present.
#
# Broadwell and later Core/Arc gens use intel-media-driver. GM45 through
# Haswell, plus CherryView/Braswell, use libva-intel-driver (i965). Pre-GM45
# chipset graphics have no package. A machine that needs both (Haswell iGPU
# plus a later Intel GPU) gets both packages.

set -euo pipefail
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"

while IFS= read -r driver; do
  [[ -n $driver ]] || continue
  if [[ $driver == "intel-media-driver" ]]; then
    TOM_PKG_DEFER=1 tom_hw_pkg_add intel-media-driver libvpl vpl-gpu-rt
  elif [[ $driver == "libva-intel-driver" ]]; then
    TOM_PKG_DEFER=1 tom_hw_pkg_add libva-intel-driver
  fi
done < <(tom-hw-intel-vaapi-driver || true)
