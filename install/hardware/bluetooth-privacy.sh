#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# New installs get BlueZ device privacy, so Bluetooth LE controllers such as Xbox Series pads keep their pairing.
# Only while nothing is paired: a device paired before may not recognise the private address, and the restart would drop a live connection.

if [[ ${TOM_FIRST_INSTALL:-0} == "1" || ${TOM_IMAGE_DEFERRED_HARDWARE:-0} == "1" ]] &&
  ! compgen -G "$(tom_target_path /var/lib/bluetooth)/*/*/info" >/dev/null; then
  tom_hw_apply_bluetooth_privacy
fi
