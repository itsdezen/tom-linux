#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Speakers and microphones on the ASUS Zenbook 14 UX3480QA (Snapdragon X
# X1-26-100). alsa-ucm-conf has no profile for its sound card, so the package
# points the card at the ThinkPad T14s profile, as alsa-ucm-conf does for the
# Zenbook A14.

if tom-hw-aarch64-qualcomm && tom-hw-match "UX3480QA"; then
  TOM_PKG_DEFER=1 tom_hw_pkg_add asus-zenbook-14-ux3480qa-audio
fi
