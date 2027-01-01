#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# NVIDIA N1x: the firmware reserves a Windows-sized GPU carve-out (62.5 GiB on
# the XPS 16, 32 GiB on the Lenovo Pro 9). Have it reserve 4 GiB from the next
# boot on; see tom_hw_apply_n1x_gpu_memory.

tom-hw-aarch64-n1x || exit 0

tom_hw_apply_n1x_gpu_memory
