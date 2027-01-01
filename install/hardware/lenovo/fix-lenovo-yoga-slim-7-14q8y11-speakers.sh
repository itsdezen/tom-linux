#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Speakers and microphones for the Lenovo Yoga Slim 7 14Q8Y11 (83QR,
# Snapdragon X2 Plus / Kalambo) and Lenovo Yoga Slim 7x Gen 11 (Snapdragon X2
# Elite / Glymur).
#
# Both device trees name the sound card GLYMUR-LENOVO-Yoga-Slim7x, whose
# AudioReach topology linux-firmware-qcom does not carry yet, so without the
# package the card never registers and there are no internal speakers or
# microphones.

if tom-hw-aarch64-qualcomm && tom-hw-match-device-tree lenovo,yoga-slim7x-gen11-kalambo lenovo,yoga-slim7x-gen11; then
  TOM_PKG_DEFER=1 tom_hw_pkg_add lenovo-yoga-slim-7-14q8y11-audio
fi
