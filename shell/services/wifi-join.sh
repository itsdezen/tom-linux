#!/bin/bash
# Join a Wi-Fi network that needs a password, or one that hides its name, with
# NetworkManager. The password is read from standard input and never appears in
# a command line, where other users could see it.
#
#   wifi-join.sh [--hidden] [--once] <name>
#
# --once keeps the network only until it is left or the computer restarts.
# Prints one word: connected, password, missing or failed.

set -uo pipefail
export LC_ALL=C

hidden=no
save=yes
while [[ ${1:-} == --* ]]; do
  case "$1" in
    --hidden) hidden=yes ;;
    --once) save=no ;;
    *) exit 2 ;;
  esac
  shift
done
name=${1:-}
[[ -n $name && $# -eq 1 ]] || exit 2
IFS= read -r password || true

# A profile that was already there keeps its other settings.
profile=""
while IFS=: read -r uuid type; do
  [[ $type == 802-11-wireless ]] || continue
  if [[ $(nmcli -g 802-11-wireless.ssid connection show "$uuid" 2>/dev/null) == "$(sed 's/[\\:]/\\&/g' <<<"$name")" ]]; then
    profile=$uuid
    break
  fi
done < <(nmcli -g UUID,TYPE connection show 2>/dev/null)

created=""
if [[ -z $profile ]]; then
  profile=$(uuidgen) || exit 1
  security=()
  [[ -z $password ]] || security=(wifi-sec.key-mgmt wpa-psk)
  # NetworkManager asks for an administrator's password to save a network for
  # everyone, but lets the user at the computer save one for themselves.
  owner=""
  if [[ $(nmcli -t general permissions 2>/dev/null) != *"settings.modify.system:yes"* ]]; then
    owner=user:$(id -un)
  fi
  if ! nmcli connection add save "$save" type wifi con-name "$name" connection.uuid "$profile" ifname '*' \
    ssid "$name" connection.permissions "$owner" 802-11-wireless.hidden "$hidden" ${security[@]+"${security[@]}"} >/dev/null 2>&1; then
    echo failed
    exit 1
  fi
  created=1
elif [[ -n $password ]]; then
  # NetworkManager would try the stored password twice before the new one, and
  # keeps it when it is set to nothing, so replace the whole section.
  method=$(nmcli -g 802-11-wireless-security.key-mgmt connection show "$profile" 2>/dev/null)
  nmcli connection modify "$profile" remove 802-11-wireless-security >/dev/null 2>&1
  nmcli connection modify "$profile" 802-11-wireless-security.key-mgmt "${method:-wpa-psk}" >/dev/null 2>&1
fi

# With a wrong password NetworkManager asks for it again, gets the same answer,
# and goes on until the time is up. Its second request shows that it was wrong.
report=$(mktemp) || exit 1
exec 4< <(exec nmcli device monitor 2>/dev/null)
monitor=$!
trap 'kill "$monitor" 2>/dev/null; rm -f "$report"' EXIT
nmcli --wait 40 connection up "$profile" passwd-file /dev/fd/3 >"$report" 2>&1 4<&- \
  3<<<"802-11-wireless-security.psk:$password" &
joining=$!
asked=0
while kill -0 "$joining" 2>/dev/null; do
  IFS= read -r -t 0.3 -u 4 line || continue
  [[ $line != *"need authentication"* ]] || asked=$((asked + 1))
  if ((asked == 2)); then
    kill "$joining" 2>/dev/null
    nmcli connection down "$profile" >/dev/null 2>&1
    echo "Secrets were required, but not accepted" >"$report"
    break
  fi
done
if wait "$joining" 2>/dev/null; then
  echo connected
  exit 0
fi
out=$(<"$report")
# A profile with a wrong password would be tried again and again.
[[ -z $created ]] || nmcli connection delete "$profile" >/dev/null 2>&1
case "$out" in
  *[Ss]ecrets\ were\ required* | *"802.1X supplicant"*) echo password ;;
  *"could not be found"* | *"No suitable device"* | *"network with specified SSID"*) echo missing ;;
  *) echo failed ;;
esac
echo "$out" >&2
exit 1
