#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Snapdragon cameras run through libcamera, which apps reach through
# PipeWire's libcamera backend.

if tom-hw-aarch64-qualcomm; then
  tom_hw_pkg_add pipewire-libcamera
fi
