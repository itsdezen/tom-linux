#!/bin/bash
# shellcheck source=../lib.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib.sh"

set -eo pipefail

# Enable thermald for Intel laptops (Sandy Bridge and newer)
# Thermald is useful for Intel Sandy Bridge (2nd gen Core, model 42/45) and newer CPUs,
# except ThinkPads with Lenovo DYTC lapmode where thermald refuses to run.

if tom-hw-intel && [[ ! -e "$(tom_hw_sys_path devices/platform/thinkpad_acpi/dytc_lapmode)" ]]; then
  # Check if Sandy Bridge or newer (model >= 42). Sandy Bridge: model 42 (mobile), 45 (desktop)
  cpu_model=$(grep -m1 "^model\s*:" "$(tom_hw_proc_path cpuinfo)" 2>/dev/null | cut -d: -f2 | tr -d ' ')
  cpu_model=${cpu_model:-0}
  if ((cpu_model >= 42)) && tom-hw-battery; then
    if [[ -n ${TOM_PKG_QUEUE_FILE:-} && -n ${TOM_SERVICE_QUEUE_FILE:-} ]]; then
      TOM_PKG_DEFER=1 tom_hw_pkg_add thermald
      printf '%s\n' thermald.service >>"$TOM_SERVICE_QUEUE_FILE"
    else
      tom_hw_pkg_add thermald
      tom_hw_service_enable thermald.service
    fi
  fi
fi
