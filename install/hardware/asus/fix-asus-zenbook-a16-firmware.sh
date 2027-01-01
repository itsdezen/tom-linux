#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# DSP firmware and Wi-Fi board data for the ASUS Zenbook A16 UX3607OA
# (Snapdragon X2 Elite).
#
# The audio DSP, which also reports the battery and charger, only runs an image
# signed for this board, and linux-firmware has no Wi-Fi board data for it. The
# package installs both. It runs before qualcomm/firmware.sh, which keeps the DSP
# driver off unless that image is already there.

if tom-hw-aarch64-qualcomm && tom-hw-match "UX3607OA"; then
  tom_hw_pkg_add asus-zenbook-a16-firmware
fi
