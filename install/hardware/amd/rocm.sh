#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# AMD's counterparts of nvidia-smi: rocminfo, amd-smi, and rocm-smi-lib, which btop's GPU panel reads AMD cards through.
# The HIP runtime comes with ollama-rocm, the one thing here that uses it.
if tom-hw-x86 && tom-hw-pci --class 03 '1002:*'; then
  TOM_PKG_DEFER=1 tom_hw_pkg_add rocminfo amdsmi rocm-smi-lib
fi
