#!/bin/bash
# Start the input method with the session when fcitx5 is installed. Defaults of
# modules, such as which languages there are, come before those of the system;
# the user's own files in ~/.config/fcitx5 come before both. Missing or failing
# input methods never stop the session.
#
# On an installed system systemd starts it again when it stops: this asks for
# tom-fcitx5.service, which runs this file with `run`. A checkout, or a session
# without that service, runs it directly.

set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
command -v fcitx5 >/dev/null || exit 0

run_guarded() {
  if command -v timeout >/dev/null 2>&1; then
    timeout 5 "$@"
  else
    "$@"
  fi
}

installed=0
if [[ ${BASH_SOURCE[0]} == "${TOM_INSTALLED_PATH:-/usr/share/tom}"/* ]]; then installed=1; fi

# Seed the user's profile and defaults once on an installed system; a custom
# profile is kept.
if ((installed)) && [[ ${1:-} != run && -f $root/default/input-methods/configure.py ]] &&
    command -v python3 >/dev/null 2>&1; then
  if command -v timeout >/dev/null 2>&1; then
    TOM_PATH=$root timeout 5 python3 "$root/default/input-methods/configure.py" configure --seed >/dev/null 2>&1 || true
  else
    TOM_PATH=$root python3 "$root/default/input-methods/configure.py" configure --seed >/dev/null 2>&1 || true
  fi
fi

if ((installed)) && [[ ${1:-} != run ]]; then
  if run_guarded systemctl --user start tom-fcitx5.service && systemctl --user is-active --quiet tom-fcitx5.service; then
    exit 0
  fi
  echo "tom-fcitx5.service did not start; starting fcitx5 without it" >&2
fi

defaults=""
for folder in "${TOM_FRAGMENTS_DIR:-/etc/tom/fragments}"/*/xdg; do
  [[ ! -d $folder/fcitx5 ]] || defaults+=$folder:
done
export XDG_CONFIG_DIRS=$defaults${XDG_CONFIG_DIRS:-/etc/xdg}
exec fcitx5 --replace
