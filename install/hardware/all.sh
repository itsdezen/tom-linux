#!/bin/bash
# Run the Tom hardware leaves in order. Leaves are idempotent; the installer,
# deferred first boot and tom-hw-refresh re-run matching leaves after hardware
# changes. The order lives in leaves.list so apply-hardware can queue the same
# steps without executing them.

set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

while IFS= read -r leaf || [[ -n $leaf ]]; do
  leaf=${leaf%%#*}
  leaf=${leaf//[[:space:]]/}
  [[ -n $leaf ]] || continue
  bash "$here/$leaf"
done <"$here/leaves.list"
