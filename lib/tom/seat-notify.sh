#!/bin/bash
# Tell everyone at a seat something from a root service, such as why a sleep
# was cancelled. Used by the bin/tom-hw-system-sleep-* hooks.

# shellcheck shell=bash

_tom_seat_bin=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../bin" && pwd)

# tom_notify_seats <title key> <body key> [name=value ...]: keys of i18n/*.json,
# in the language each person chose. A message that cannot be delivered is
# reported to the journal and never changes what the caller does.
tom_notify_seats() {
  local uid user home
  while read -r uid user; do
    home=$(getent passwd "$user" | cut -d: -f6)
    # Nothing of root's may choose the language for them.
    # shellcheck disable=SC2016
    runuser -u "$user" -- env -u XDG_CONFIG_HOME -u TOM_LANG -u LC_ALL -u LC_MESSAGES \
      HOME="$home" XDG_RUNTIME_DIR="/run/user/$uid" \
      DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
      bash -c '
        bin=$1 title=$2 body=$3
        shift 3
        chosen=$(sed -n "s/^[[:space:]]*language[[:space:]]*=[[:space:]]*//p" "$HOME/.config/tom/language.conf" 2>/dev/null | tail -n 1)
        [[ -z $chosen ]] || export TOM_LANG=$chosen
        title=$("$bin/tom-i18n" t "$title") && body=$("$bin/tom-i18n" t "$body" "$@") &&
          "$bin/tom-notification-send" -u critical "$title" "$body"
      ' _ "$_tom_seat_bin" "$@" >/dev/null </dev/null ||
      echo "Could not notify $user about it on the desktop" >&2
  done < <(loginctl list-sessions --no-legend 2>/dev/null | awk '$4 ~ /^seat/ { print $2, $3 }' | sort -u)
}
