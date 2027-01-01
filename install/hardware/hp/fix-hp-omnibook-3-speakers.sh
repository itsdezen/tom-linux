#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Speakers, headset and microphones for the HP OmniBook 3 (Snapdragon X
# X1-26-100).
#
# The sound card asks for a board-named topology that linux-firmware doesn't
# carry, so without the package it never registers and there is no speaker or
# microphone. alsa-ucm-conf's ThinkPad T14s profile already matches it.
#
# The OmniBook 3 16-ct0 (Snapdragon C1) shares the product name but not the
# sound card; fix-hp-omnibook-3-16-ct0-speakers.sh covers it.

if tom-hw-aarch64-qualcomm && tom-hw-match "OmniBook 3 Laptop" &&
  ! tom-hw-match-device-tree hp,omnibook-3-16-ct0; then
  TOM_PKG_DEFER=1 tom_hw_pkg_add hp-omnibook-3-audio
fi
