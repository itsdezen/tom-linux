#!/bin/bash
# Switch to the next input source through the shell helper, which edits the
# Fcitx profile and asks the running Fcitx to switch. When Fcitx is absent or
# has at most one source, take the next Hyprland keyboard layout instead.

set -uo pipefail

ROOT=${TOM_PATH:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)}
HELPER="$ROOT/shell/services/input-sources.py"

remote_check() {
  if command -v timeout >/dev/null 2>&1; then
    timeout 1 fcitx5-remote --check >/dev/null 2>&1
  else
    fcitx5-remote --check >/dev/null 2>&1
  fi
}
if command -v fcitx5-remote >/dev/null 2>&1 && remote_check; then
  count=$(python3 "$HELPER" list 2>/dev/null | python3 -c 'import json,sys; print(len(json.load(sys.stdin).get("items", [])))' 2>/dev/null || echo 0)
  if (( count > 1 )); then
    exec python3 "$HELPER" next
  fi
fi
hyprctl switchxkblayout all next >/dev/null 2>&1 || true
