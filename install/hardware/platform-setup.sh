#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# The platform packages' own setup, last so it builds on every other leaf
# (tom_hw_lifecycle_dispatch setup-boot and setup-system, see
# docs/architecture.md): the boot package's first, then the runtime
# package's. A no-op where the platform registers none. An image's first boot
# says so: there the network may be down, and a boot-file rebuild is asked for
# rather than built, since the deferred setup rebuilds once after its last step.
if [[ ${TOM_IMAGE_DEFERRED_HARDWARE:-} == "1" ]]; then
  tom_hw_lifecycle_dispatch setup-boot image-first-boot
  tom_hw_lifecycle_dispatch setup-system image-first-boot
else
  tom_hw_lifecycle_dispatch setup-boot
  tom_hw_lifecycle_dispatch setup-system
fi
