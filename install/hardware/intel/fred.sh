#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Enable Flexible Return and Event Delivery on Intel Panther Lake.

# Left alone once set, so a rerun is not a boot image change to rebuild for.
if tom-hw-intel-ptl && [[ $(tom_hw_boot_cmdline get intel-panther-lake-fred) != *fred=on* ]]; then
  tom_hw_boot_cmdline set intel-panther-lake-fred fred=on
fi
