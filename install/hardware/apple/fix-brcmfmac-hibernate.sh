#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

if tom-hw-match '^MacBookPro12,1$' && tom-hw-pci 14e4:43ba; then
  # Every sleep that writes a hibernation image saves the driver's state, so each is guarded.
  for unit in systemd-hibernate systemd-hybrid-sleep systemd-suspend-then-hibernate; do
    tom_hw_install 644 "$TOM_HW_DEFAULTS_DIR/systemd/system/tom-brcmfmac-hibernate.conf" \
      "$(tom_target_path /etc/systemd/system)/$unit.service.d/tom-brcmfmac.conf"
  done
  tom_hw_daemon_reload
fi
