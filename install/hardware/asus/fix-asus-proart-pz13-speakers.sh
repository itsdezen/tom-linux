#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Speakers and microphones for the ASUS ProArt PZ13 HT5306QA (Snapdragon X Plus
# X1P-42-100).
#
# The sound card asks for a board-named topology that linux-firmware doesn't
# carry, so without the package it never registers and there is no speaker or
# microphone. Its UCM profile comes with alsa-ucm-conf.

if tom-hw-aarch64-qualcomm && tom-hw-match "HT5306QA"; then
  TOM_PKG_DEFER=1 tom_hw_pkg_add asus-proart-pz13-audio
fi
