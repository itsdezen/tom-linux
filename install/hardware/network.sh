#!/bin/bash
# shellcheck source=lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

set -eo pipefail

# Fresh Tom uses NetworkManager. Retire legacy systemd-networkd state from
# archinstall's "copy ISO network" mode, which competes with NetworkManager.
disable_units=(
  iwd.service
  systemd-networkd.service
  systemd-networkd.socket
  systemd-networkd-varlink.socket
  systemd-networkd-varlink-metrics.socket
  systemd-networkd-resolve-hook.socket
  systemd-networkd-wait-online.service
)
tom_hw_service_disable "${disable_units[@]}"
tom_hw_service_mask systemd-networkd-wait-online.service

stock_networkd_file() {
  local file="$1"
  [[ -f $file ]] || return 1
  case "$(basename "$file")" in
    20-ethernet.network | 20-wlan.network | 20-wwan.network) ;;
    *) return 1 ;;
  esac
  grep -Eq '^[[:space:]]*DHCP=yes[[:space:]]*$' "$file" || return 1
  grep -Eq '^[[:space:]]*Name=(en\*|eth\*|wl\*|ww\*)[[:space:]]*$' "$file" || return 1
}

network_dir=$(tom_target_path /etc/systemd/network)
backup_dir="$network_dir/tom-networkd-retired-$(date +%Y%m%d%H%M%S)"
for file in "$network_dir/20-ethernet.network" "$network_dir/20-wlan.network" "$network_dir/20-wwan.network"; do
  if stock_networkd_file "$file"; then
    mkdir -p "$backup_dir"
    mv "$file" "$backup_dir/"
  fi
done

if tom_hw_live && command -v systemctl >/dev/null 2>&1 &&
  systemctl is-active --quiet NetworkManager.service 2>/dev/null; then
  tom_hw_service_stop systemd-networkd.service
fi
