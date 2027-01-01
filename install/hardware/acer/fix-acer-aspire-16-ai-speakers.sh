#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Speakers, headset and microphones for the Acer Aspire 16 AI A16-11M
# (Snapdragon X X1-26-100).
#
# The sound card asks for a board-named topology that linux-firmware doesn't
# carry, so without the package it never registers and there is no speaker or
# microphone. Its UCM profile comes with alsa-ucm-conf.

if tom-hw-aarch64-qualcomm && tom-hw-match "Aspire A16-11M"; then
  TOM_PKG_DEFER=1 tom_hw_pkg_add acer-aspire-16-ai-audio
fi
