#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# An install chroot shares the live ISO's radios. Apply the country at target boot.
tom_hw_apply_wifi_country --persist-only
