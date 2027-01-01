#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# Install OpenRazer on Razer laptops so the keyboard lighting follows the theme.

if tom-hw-razer; then
  # --ask 4 lets pacman replace a hand-installed openrazer-driver-dkms, which conflicts.
  if tom_hw_pkg_present openrazer-driver-dkms; then
    tom_hw_pkg_add linux-tom-openrazer openrazer-driver
  else
    TOM_PKG_DEFER=1 tom_hw_pkg_add linux-tom-openrazer openrazer-driver
  fi

  # Only the openrazer group may write the lighting controls. Create the system
  # group up front when openrazer-driver is deferred so usermod does not need a
  # separate post-flush queue; systemd-sysusers is a no-op once it exists.
  if [[ -n ${TOM_INSTALL_USER:-} ]] && tom_hw_live; then
    groupadd -rf openrazer
    usermod -aG openrazer "$TOM_INSTALL_USER"
  else
    groups_file=$(tom_target_path /var/lib/tom/provisioning/groups)
    mkdir -p "$(dirname -- "$groups_file")"
    grep -qxF openrazer "$groups_file" 2>/dev/null || echo openrazer >>"$groups_file"
  fi
fi
