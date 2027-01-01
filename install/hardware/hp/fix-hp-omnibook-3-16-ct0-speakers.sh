#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Speakers, headset and microphones for the HP OmniBook 3 16-ct0 (Snapdragon
# C1, sc7280).
#
# The sound card asks for a board-named topology and UCM profile that
# linux-firmware and alsa-ucm-conf do not carry, so without the package it never
# registers and there is no speaker, headset or microphone.

if tom-hw-aarch64-qualcomm && tom-hw-match-device-tree hp,omnibook-3-16-ct0; then
  TOM_PKG_DEFER=1 tom_hw_pkg_add hp-omnibook-3-16-ct0-audio
fi
