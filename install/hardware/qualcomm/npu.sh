#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Grant active local desktop session access to the Qualcomm Hexagon NPU
# (/dev/fastrpc-cdsp) and system DMA heap (/dev/dma_heap/system).

if tom-hw-aarch64-qualcomm; then
  tom_hw_install 644 "$TOM_HW_DEFAULTS_DIR/udev/qualcomm-hexagon-npu.rules" \
    "$(tom_target_path /etc/udev/rules.d/70-qualcomm-hexagon-npu.rules)"

  if tom_hw_udev_ready && ! tom_hw_in_chroot 2>/dev/null; then
    udevadm control --reload-rules || true
    udevadm trigger --action=add --sysname-match=fastrpc-cdsp || true
    udevadm trigger --action=add --subsystem-match=dma_heap --sysname-match=system || true
    udevadm settle || true
  fi
fi
