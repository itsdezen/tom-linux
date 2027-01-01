#!/bin/bash
# The graphical login for greetd, with the text login behind it: whatever goes
# wrong here, someone can still log in. In /etc/greetd/config.toml:
#
#   command = "bash /usr/share/tom/config/hypr/greeter.sh"
#
# `tom.login=text` on the kernel command line asks for the text login.
#
# With `auto` it is the first session after an encrypted disk was unlocked, and
# starts the desktop of its user at once (bin/tom-autologin). When it ends, or
# with `tom.login=text`, greetd goes on to the login. The session itself runs
# through greeter-session.sh (Hyprland under uwsm).

set -uo pipefail

tom=${TOM_PATH:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)}
export TOM_PATH=$tom

# Inside Hyprland: ask, then end it. Quickshell ends with 0 once greetd has the
# session to start.
if [[ ${1:-} == ask ]]; then
  quickshell -p "$tom/shell/greeter.qml" && : >"$TOM_GREETER/done"
  hyprctl dispatch 'hl.dsp.exit()' >/dev/null
  exit 0
fi

text_login() { exec agreety --cmd "$tom/config/hypr/greeter-session.sh"; }

wants_text() { [[ " $(cat "${TOM_CMDLINE:-/proc/cmdline}" 2>/dev/null) " == *" tom.login=text "* ]]; }

start_session() {
  # greetd clears the session class after PAM, so restore it before launching.
  export XDG_SESSION_CLASS=user
  if [[ -n ${TOM_SESSION:-} ]]; then exec "$TOM_SESSION"; fi
  exec "$tom/config/hypr/greeter-session.sh"
}

if [[ ${1:-} == auto ]]; then
  if wants_text; then exit 0; fi
  start_session
fi

if wants_text; then text_login; fi
command -v Hyprland >/dev/null && command -v quickshell >/dev/null || text_login
[[ -n ${GREETD_SOCK:-} && -n ${XDG_RUNTIME_DIR:-} ]] || text_login

TOM_GREETER=$(mktemp -d "$XDG_RUNTIME_DIR/tom-greeter.XXXXXX") || text_login
export TOM_GREETER XDG_CONFIG_HOME=$TOM_GREETER/config XDG_STATE_HOME=$TOM_GREETER/state XDG_CACHE_HOME=$TOM_GREETER/cache
mkdir -p "$XDG_CONFIG_HOME/tom" "$XDG_STATE_HOME" "$XDG_CACHE_HOME" || text_login
# The language of the system; the shell falls back to English by itself.
language=$(sed -n 's/^LANG=["'\'']\{0,1\}\([A-Za-z]*\).*/\1/p' "${TOM_LOCALE_CONF:-/etc/locale.conf}" 2>/dev/null | head -n 1)
[[ -z $language ]] || printf 'language=%s\n' "$language" >"$XDG_CONFIG_HOME/tom/language.conf"

# Let aquamarine adopt the boot splash's last frame while it is held for the
# first compositor after it.
if [[ -e /run/tom-splash-hold/adopt ]]; then
  export AQ_SPLASH_ADOPT=1
else
  unset AQ_SPLASH_ADOPT
fi

Hyprland --config "$tom/config/hypr/greeter.lua" >"$TOM_GREETER/log" 2>&1
[[ ! -e $TOM_GREETER/done ]] || exit 0
printf 'The graphical login did not work; see %s\n' "$TOM_GREETER/log" >&2
text_login
