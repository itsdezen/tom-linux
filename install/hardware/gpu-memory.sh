#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# Integrated AMD and Intel GPUs: map all of RAM but 8 GiB rather than half;
# see tom_hw_apply_gpu_memory.

tom_hw_apply_gpu_memory
