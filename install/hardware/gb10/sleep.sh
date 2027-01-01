#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# NVIDIA ships DGX OS with system sleep off, and suspend has not been shown to
# work on GB10 machines. Match that until it is supported.
sleep_config_dir=${TOM_SLEEP_CONFIG_DIR:-$(tom_target_path /etc/systemd/sleep.conf.d)}

if tom-hw-aarch64-gb10; then
  mkdir -p "$sleep_config_dir"
  cat >"$sleep_config_dir/tom-sleep-disabled.conf" <<'CONF'
[Sleep]
AllowSuspend=no
AllowHibernation=no
AllowSuspendThenHibernate=no
AllowHybridSleep=no
CONF
fi
