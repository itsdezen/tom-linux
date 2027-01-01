#!/bin/bash
# Start the input method with the session, if a module brought one. Defaults of
# modules, such as which languages there are, come before those of the system;
# the user's own files in ~/.config/fcitx5 come before both.
#
# On an installed system systemd starts it again when it stops: this asks for
# tom-fcitx5.service, which runs this file with `run`. A checkout, or a session
# without that service, runs it directly.

set -uo pipefail

command -v fcitx5 >/dev/null || exit 0

if [[ ${1:-} != run && ${BASH_SOURCE[0]} == "${TOM_INSTALLED_PATH:-/usr/share/tom}"/* ]]; then
  systemctl --user start tom-fcitx5.service && systemctl --user is-active --quiet tom-fcitx5.service && exit 0
  echo "tom-fcitx5.service did not start; starting fcitx5 without it" >&2
fi

defaults=""
for folder in "${TOM_FRAGMENTS_DIR:-/etc/tom/fragments}"/*/xdg; do
  [[ ! -d $folder/fcitx5 ]] || defaults+=$folder:
done
export XDG_CONFIG_DIRS=$defaults${XDG_CONFIG_DIRS:-/etc/xdg}
exec fcitx5 --replace
