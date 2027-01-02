#!/bin/bash
# S0 (session helpers) — notifications, the list picker, restarting sound and
# fcitx5, following a virtual sound output, encrypted hibernation swaps, the
# messages of the sleep hooks, and `tom keyboard input-methods`. Every system
# tool is a stand-in; nothing of the running session is touched.
#
# TOM_QML_PYTHON names a Python with PySide6, for the picker's window.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/home/.config/tom"
export CALLS="$TMP/calls"
stand_in() { { echo '#!/bin/bash'; cat; } >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }
# Only what a helper gets from the session: no real bus, compositor or sound.
run() {
  : >"$CALLS"
  env -i PATH="$TMP/bin:$PROJECT_ROOT/bin:/usr/bin:/bin" HOME="$TMP/home" CALLS="$CALLS" \
    TMPDIR="$TMP" WAYLAND_DISPLAY=stand-in TOM_RESTART_AUDIO_TRIES=2 TOM_RESTART_AUDIO_DELAY=0 \
    PYTHONDONTWRITEBYTECODE=1 ${LANGUAGE_OF_TEST:+"TOM_LANG=$LANGUAGE_OF_TEST"} ${ENVIRONMENT[@]+"${ENVIRONMENT[@]}"} "$@"
}
ENVIRONMENT=()
status() { local code=0; run "$@" >"$TMP/out" 2>"$TMP/err" || code=$?; echo "$code"; }

helpers=(notification-send menu-select restart-xcompose restart-audio audio-output-sink hibernation-encrypted keyboard-input-methods)
for helper in "${helpers[@]}"; do
  [[ -x bin/tom-$helper ]] || fail "bin/tom-$helper is missing or not executable"
  bash -n "bin/tom-$helper"
done
bash -n lib/tom/seat-notify.sh
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning "${helpers[@]/#/bin/tom-}" lib/tom/seat-notify.sh bin/tom-hw-system-sleep-*
fi

# --- no command that is not there --------------------------------------------
for gone in tom-launch-editor tom-launch-shell tom-provision-owner tom-system-sleep "tom-system hibernate"; do
  if grep -rnE "$gone([^a-z-]|$|-(brcm|face))" bin config default etc install lib packages shell; then
    fail "a reference to $gone, which Tom does not have"
  fi
done
while IFS= read -r command; do
  [[ -x bin/$command ]] || fail "default/input-methods calls $command, which does not exist"
done < <(grep -ohE '"tom-[a-z0-9-]+"' default/input-methods/*.py | grep -vE 'tom-input' | tr -d '"' | sort -u)
pass "the ported files name only commands that exist"

# --- notifications -----------------------------------------------------------
stand_in notify-send <<<'printf "[%s]" "$@" >>"$CALLS"; exit "${NOTIFY_STATUS:-0}"'
assert_eq "$(status tom-notification-send -u critical "A title" "A body")" 0 "a notification"
assert_eq "$(cat "$CALLS")" "[--app-name=Tom][-u][critical][A title][A body]" "goes to notify-send as Tom"
ENVIRONMENT=(NOTIFY_STATUS=3)
assert_eq "$(status tom-notification-send title)" 3 "a failure is passed on"
ENVIRONMENT=()
assert_eq "$(status tom-notification-send)" 2 "a title is needed"

# --- restarting sound and fcitx5 ---------------------------------------------
stand_in systemctl <<'EOL'
echo "$*" >>"$CALLS"
[[ $2 != is-active ]] || exit "${UNIT_ACTIVE:-0}"
[[ $2 != cat ]] || exit "${UNIT_THERE:-0}"
EOL
stand_in pactl <<<'exit "${SOUND:-0}"'
assert_eq "$(status tom-restart-audio)" 0 "sound restarts"
assert_contains "$(cat "$CALLS")" "--user restart pipewire.service wireplumber.service pipewire-pulse.service" "with all its services"
ENVIRONMENT=(SOUND=1)
assert_eq "$(status tom-restart-audio)" 1 "sound that does not come back is an error"
assert_contains "$(cat "$TMP/err")" "sound did not come back" "which is said"
ENVIRONMENT=()

stand_in fcitx5 <<<'echo "fcitx5 $*" >>"$CALLS"'
assert_eq "$(status tom-restart-xcompose)" 0 "fcitx5 restarts"
assert_contains "$(cat "$CALLS")" "--user restart tom-fcitx5.service" "through its service"
ENVIRONMENT=(UNIT_ACTIVE=3)
assert_eq "$(status tom-restart-xcompose)" 1 "a service that did not start is an error"
ENVIRONMENT=(WAYLAND_DISPLAY=)
assert_eq "$(status tom-restart-xcompose)" 1 "not outside the desktop"
ENVIRONMENT=(UNIT_THERE=1)
assert_eq "$(status tom-restart-xcompose)" 0 "without the service"
for _ in {1..50}; do grep -q '^fcitx5' "$CALLS" && break; sleep 0.1; done
assert_contains "$(cat "$CALLS")" "fcitx5 --replace" "fcitx5 is started directly"
ENVIRONMENT=()

# An installed system starts it through the service, which runs the same file.
mkdir -p "$TMP/installed/config/hypr"
cp config/hypr/input-method.sh "$TMP/installed/config/hypr/"
ENVIRONMENT=(TOM_INSTALLED_PATH="$TMP/installed")
assert_eq "$(status bash "$TMP/installed/config/hypr/input-method.sh")" 0 "the session starts the input method"
assert_contains "$(cat "$CALLS")" "--user start tom-fcitx5.service" "through its service"
assert_not_contains "$(cat "$CALLS")" "fcitx5 --replace" "and not twice"
run bash "$TMP/installed/config/hypr/input-method.sh" run
assert_eq "$(cat "$CALLS")" "fcitx5 --replace" "the service runs fcitx5 itself"
ENVIRONMENT+=(UNIT_ACTIVE=3)
run bash "$TMP/installed/config/hypr/input-method.sh" 2>/dev/null
assert_contains "$(cat "$CALLS")" "fcitx5 --replace" "without a working service it starts anyway"
ENVIRONMENT=()
assert_contains "$(cat default/systemd/user/tom-fcitx5.service)" \
  "ExecStart=/bin/bash /usr/share/tom/config/hypr/input-method.sh run" "the service keeps the defaults of the modules"
assert_contains "$(cat default/systemd/user/tom-fcitx5.service)" "ConditionPathExists=/usr/bin/fcitx5" "the service is guarded when fcitx5 is absent"
assert_contains "$(cat default/systemd/user/tom-fcitx5.service)" "StartLimitBurst=3" "a crash loop is bounded"
mkdir -p "$TMP/empty-path"
assert_eq "$(env -i PATH="$TMP/empty-path" /bin/bash "$PROJECT_ROOT/config/hypr/input-method.sh" >/dev/null 2>&1; echo $?)" 0 \
  "a missing fcitx5 never breaks session startup"
pass "sound and fcitx5 restart, and say when they do not"

# --- where a virtual output plays --------------------------------------------
stand_in pw-dump <<'EOL'
cat <<'JSON'
[{"id":1,"type":"PipeWire:Interface:Node","info":{"props":{"node.name":"speakers","media.class":"Audio/Sink","device.id":9}}},
 {"id":2,"type":"PipeWire:Interface:Node","info":{"props":{"node.name":"tuning","media.class":"Audio/Sink","node.link-group":"a"}}},
 {"id":3,"type":"PipeWire:Interface:Node","info":{"props":{"node.name":"tuning_output","media.class":"Stream/Output/Audio","node.link-group":"a"}}},
 {"id":4,"type":"PipeWire:Interface:Node","info":{"props":{"node.name":"effects","media.class":"Audio/Sink","node.link-group":"b"}}},
 {"id":5,"type":"PipeWire:Interface:Node","info":{"props":{"node.name":"effects_output","media.class":"Stream/Output/Audio","node.link-group":"b"}}},
 {"id":6,"type":"PipeWire:Interface:Node","info":{"props":{"node.name":"loop","media.class":"Audio/Sink","node.link-group":"c"}}},
 {"id":7,"type":"PipeWire:Interface:Node","info":{"props":{"node.name":"loop_output","media.class":"Stream/Output/Audio","node.link-group":"c"}}},
 {"id":8,"type":"PipeWire:Interface:Node","info":{"props":{"node.name":"loose","media.class":"Audio/Sink","node.link-group":"d"}}},
 {"id":10,"type":"PipeWire:Interface:Link","info":{"output-node-id":3,"input-node-id":1}},
 {"id":11,"type":"PipeWire:Interface:Link","info":{"output-node-id":5,"input-node-id":2}},
 {"id":12,"type":"PipeWire:Interface:Link","info":{"output-node-id":7,"input-node-id":6}}]
JSON
EOL
stand_in pactl <<<'echo effects'
for sink in speakers tuning effects ""; do
  assert_eq "$(run tom-audio-output-sink ${sink:+"$sink"})" speakers "the output behind ${sink:-the default sink}"
done
for sink in loop loose missing; do assert_eq "$(status tom-audio-output-sink "$sink")" 1 "no output behind $sink"; done
pass "a virtual sound output is followed to the real one"

# --- encrypted hibernation ---------------------------------------------------
sys="$TMP/sys" proc="$TMP/proc" fstab="$TMP/fstab"
mkdir -p "$sys/class/block"/{sda2,sdb1,md0/slaves,dm-0/dm,dm-0/slaves,dm-1/dm,dm-1/slaves,dm-2/dm,dm-2/slaves} "$sys/fs/btrfs/one/devices" "$proc"
echo CRYPT-LUKS2-0123-root >"$sys/class/block/dm-0/dm/uuid"
ln -s ../../sda2 "$sys/class/block/dm-0/slaves/sda2"
echo LVM-abc >"$sys/class/block/dm-1/dm/uuid"
ln -s ../../dm-0 "$sys/class/block/dm-1/slaves/dm-0"
echo CRYPT-VERITY-abc >"$sys/class/block/dm-2/dm/uuid"
ln -s ../../sda2 "$sys/class/block/dm-2/slaves/sda2"
ln -s ../../dm-0 "$sys/class/block/md0/slaves/dm-0"
ln -s ../../sdb1 "$sys/class/block/md0/slaves/sdb1"
ln -s ../../../../class/block/dm-0 "$sys/fs/btrfs/one/devices/dm-0"
# As findmnt does for a file that is not there.
stand_in findmnt <<<'[[ ${@: -1} == "${MOUNTED:-/swap}" ]] && echo "${FILESYSTEM:-btrfs one /dev/mapper/root[/@swap]}"'
hibernation() { # <active swaps> <fstab lines>
  printf 'Filename Type Size Used Priority\n%s\n' "$1" >"$proc/swaps"
  printf '# a comment\n%s\n' "$2" >"$fstab"
  ENVIRONMENT+=(TOM_SYS_ROOT="$sys" TOM_PROC_ROOT="$proc" TOM_FSTAB_PATH="$fstab")
  status tom-hibernation-encrypted
}
zram='/dev/zram0 partition 8 0 100'
file='/swap/swapfile none swap noauto 0 0'
if [[ $(id -u) -eq 0 ]]; then
  skip "encrypted hibernation" "root always reads the live system"
else
  assert_eq "$(hibernation "$zram" "")" 1 "zram alone holds no image"
  assert_eq "$(hibernation "$zram" "$file")" 0 "a swapfile on encrypted Btrfs that is off until then"
  assert_eq "$(hibernation "/dev/dm-1 partition 8 0 -2" "")" 0 "LVM on LUKS"
  assert_eq "$(hibernation "/dev/sda2 partition 8 0 -2" "")" 1 "a plain partition"
  assert_eq "$(hibernation "/dev/dm-0 partition 8 0 -2" "/dev/sda2 none swap defaults 0 0")" 1 "one plain swap among others"
  assert_eq "$(hibernation "/dev/md0 partition 8 0 -2" "")" 1 "RAID of an encrypted and a plain disk"
  assert_eq "$(hibernation "/dev/dm-2 partition 8 0 -2" "")" 1 "verity does not encrypt"
  assert_eq "$(hibernation "" "UUID=0-0 none swap defaults 0 0")" 1 "a swap that is not there"
  ENVIRONMENT=(FILESYSTEM="ext4 two /dev/sda2")
  assert_eq "$(hibernation "" "$file")" 1 "a swapfile on a plain disk"
  ENVIRONMENT=(FILESYSTEM="ext4 two /dev/dm-0")
  assert_eq "$(hibernation "" "$file")" 0 "a swapfile on an encrypted disk"
  ln -s ../../../../class/block/sdb1 "$sys/fs/btrfs/one/devices/sdb1"
  ENVIRONMENT=()
  assert_eq "$(hibernation "" "$file")" 1 "Btrfs over an encrypted and a plain disk"
  ENVIRONMENT=(MOUNTED=/nowhere)
  assert_eq "$(hibernation "" "$file")" 1 "a filesystem that cannot be read"
fi
ENVIRONMENT=()
pass "hibernation counts as encrypted only when every swap is"

# --- why a hibernation was cancelled -----------------------------------------
mkdir -p "$TMP/module/holders/other" "$TMP/run" "$TMP/camera" "$TMP/fd/77/fd"
stand_in loginctl <<<'printf "%s\n" "1 1000 ada seat0 9 user tty1 no -" "2 1000 ada seat0 9 user tty2 no -" "3 1001 bob - 9 user pts/1 no -"'
stand_in getent <<<'echo "$2:x:1000:1000::$HOME:/bin/bash"'
stand_in runuser <<<'[[ $1 == -u && $3 == -- ]] || exit 9; echo "as $2" >>"$CALLS"; shift 3; exec "$@"'
stand_in modprobe <<<'exit 1'
stand_in notify-send <<<'printf "%s\n" "$DBUS_SESSION_BUS_ADDRESS" "$@" >>"$CALLS"; exit "${NOTIFY_STATUS:-0}"'
ENVIRONMENT=(TOM_BRCMFMAC_MODULE="$TMP/module" TOM_BRCMFMAC_RUN="$TMP/run" LC_ALL=vi_VN.UTF-8)
assert_eq "$(status tom-hw-system-sleep-brcmfmac pre)" 1 "a Wi-Fi driver in use cancels the sleep"
assert_eq "$(cat "$CALLS")" "$(printf '%s\n' "as ada" "unix:path=/run/user/1000/bus" --app-name=Tom -u critical \
  "$(TOM_LANG=en bin/tom-i18n t hibernate.wifi_cancelled_title)" "$(TOM_LANG=en bin/tom-i18n t hibernate.wifi_cancelled_body)")" \
  "each person at a seat is told once, and not in the language of root"
echo "language=vi" >"$TMP/home/.config/tom/language.conf"
status tom-hw-system-sleep-brcmfmac pre >/dev/null
read -r expected_title < <(env TOM_LANG=vi bin/tom-i18n t hibernate.wifi_cancelled_title)
assert_contains "$(cat "$CALLS")" "$expected_title" "but in their own"
ENVIRONMENT+=(NOTIFY_STATUS=1)
assert_eq "$(status tom-hw-system-sleep-brcmfmac pre)" 1 "a message that fails does not change the answer"
assert_contains "$(cat "$TMP/err")" "Could not notify ada" "and is in the journal"
rm "$TMP/home/.config/tom/language.conf"
ln -s /dev/video0 "$TMP/fd/77/fd/3"
echo "cheese" >"$TMP/fd/77/comm"
ENVIRONMENT=(TOM_FACETIMEHD_MODULE="$TMP/camera" TOM_FACETIMEHD_RUN="$TMP/run" TOM_FACETIMEHD_PROC="$TMP/fd")
assert_eq "$(status tom-hw-system-sleep-facetimehd pre)" 1 "a camera in use cancels the sleep"
assert_contains "$(cat "$CALLS")" "Close cheese, then try again." "and names the app"
rm -r "$TMP/fd/77"
status tom-hw-system-sleep-facetimehd pre >/dev/null
assert_contains "$(cat "$CALLS")" "Close the app that uses the camera, then try again." "or says that it is unknown"
ENVIRONMENT=()
pass "the sleep hooks say why hibernation was cancelled"

# --- the picker's command ----------------------------------------------------
stand_in quickshell <<'EOL'
printf '%s\n' "$TOM_MENU_SELECT" >>"$CALLS"
[[ -z ${ANSWER:-} ]] || printf '%s\n' "$ANSWER" >"$TOM_MENU_SELECT_RESULT"
exit "${SHELL_STATUS:-0}"
EOL
ENVIRONMENT=('ANSWER={"chosen":["b c"]}')
assert_eq "$(run tom-menu-select "A title" a "b c")" "b c" "the choice is printed"
assert_eq "$(jq -c . "$CALLS")" '{"title":"A title","multiple":false,"change":[],"options":["a","b c"],"selected":[]}' "what the window is asked"
ENVIRONMENT=('ANSWER={"chosen":[]}')
assert_eq "$(run tom-menu-select T a -- --multiple --selected a --on-change '["x","y"]')" "" "nothing is a choice, too"
assert_eq "$(jq -c '[.multiple, .change, .selected]' "$CALLS")" '[true,["x","y"],["a"]]' "with switches"
ENVIRONMENT=('ANSWER={"chosen":null}')
assert_eq "$(status tom-menu-select T a)" 1 "closing it is no choice"
ENVIRONMENT=()
assert_eq "$(status tom-menu-select T a)" 2 "no answer is an error"
ENVIRONMENT=(SHELL_STATUS=1 'ANSWER={"chosen":["a"]}')
assert_eq "$(status tom-menu-select T a)" 2 "so is a shell that fails"
ENVIRONMENT=(WAYLAND_DISPLAY=)
assert_eq "$(status tom-menu-select T a)" 2 "and no desktop"
ENVIRONMENT=()
assert_eq "$(status tom-menu-select T)" 2 "a list is needed"
assert_eq "$(status tom-menu-select T a -- --on-change 'rm x')" 2 "a command is a JSON array"
pass "tom-menu-select asks and answers"

# --- choosing input methods --------------------------------------------------
export FCITX="$TMP/fcitx.json"
reset_fcitx() { echo '{"layout":"us","items":[["keyboard-us",""],["unikey",""]],"available":["keyboard-us","unikey","mozc"]}' >"$FCITX"; }
stand_in fcitx5-remote <<<'[[ ${1:-} != -q ]] || { echo Default; exit; }; [[ ${1:-} == -c ]] || echo 1'
cat >"$TMP/bin/busctl" <<'EOL'
#!/usr/bin/env python3
import json, os, sys
path, args = os.environ["FCITX"], sys.argv[1:]
state = json.load(open(path))
if "InputMethodGroupInfo" in args: print(json.dumps({"data": [state["layout"], state["items"]]}))
elif "AvailableInputMethods" in args: print(json.dumps({"data": [[[name, name] for name in state["available"]]]}))
elif "SetInputMethodGroupInfo" in args:
    values = args[args.index("ssa(ss)") + 4:]
    state["items"] = [list(pair) for pair in zip(values[::2], values[1::2])]
    json.dump(state, open(path, "w"))
elif "Save" not in args: sys.exit(1)
EOL
chmod +x "$TMP/bin/busctl"
stand_in tom-pkg-present <<<'exit 1'
# Stands in for the window: switches one option and gives the answer back.
stand_in quickshell <<'EOL'
printf '%s\n' "$TOM_MENU_SELECT" >>"$CALLS"
wanted=$(jq -c --arg add "$ADD" '.selected + [$add]' <<<"$TOM_MENU_SELECT")
mapfile -t change < <(jq -r '.change[]' <<<"$TOM_MENU_SELECT")
if now=$("${change[@]}" "$wanted" 2>/dev/null); then echo "now $now" >>"$CALLS"; fi
echo '{"chosen":null}' >"$TOM_MENU_SELECT_RESULT"
EOL
stand_in notify-send <<<'printf "[%s]" "$@" >>"$CALLS"'
items() { jq -c '[.items[][0]]' "$FCITX"; }
reset_fcitx
ENVIRONMENT=(FCITX="$FCITX" ADD="Japanese (Mozc)")
assert_eq "$(status tom-keyboard-input-methods)" 0 "input methods are chosen"
assert_eq "$(head -n 1 "$CALLS" | jq -c '[.title, .multiple, .selected, (.options | index("Korean (Hangul)") != null)]')" \
  '["Input methods",true,["Vietnamese (Telex)"],true]' "from the presets and what is in use"
assert_eq "$(items)" '["keyboard-us","unikey","mozc"]' "a new one comes after the others"
assert_contains "$(cat "$CALLS")" 'now ["Vietnamese (Telex)", "Japanese (Mozc)"]' "and the window hears what is in effect"
assert_contains "$(cat "$TMP/home/.config/fontconfig/conf.d/50-tom-input-method.conf")" "CJK JP" "with its font"
reset_fcitx
ENVIRONMENT=(FCITX="$FCITX" ADD="Korean (Hangul)")
assert_eq "$(status tom-keyboard-input-methods)" 0 "an engine that is missing"
assert_eq "$(items)" '["keyboard-us","unikey"]' "changes nothing"
assert_contains "$(cat "$CALLS")" "[The input methods were not changed][Install fcitx5-hangul to type with Korean (Hangul).]" "and says what to install"
LANGUAGE_OF_TEST="vi"
status tom-keyboard-input-methods >/dev/null
assert_contains "$(cat "$CALLS")" "Hãy cài fcitx5-hangul để gõ bằng Korean (Hangul)." "in Vietnamese as well"
LANGUAGE_OF_TEST=""
stand_in fcitx5-remote <<<'exit 1'
assert_eq "$(status tom-keyboard-input-methods)" 1 "not while fcitx5 is off"
assert_contains "$(cat "$TMP/err")" "tom restart xcompose" "which says how to start it"
ENVIRONMENT=()
pass "tom keyboard input-methods changes the group of fcitx5"

# --- existing fcitx configs get ShareInputState=All, explicit values stay ----------
grep -q '^ShareInputState=All$' config/fcitx5/config || fail "config/fcitx5/config has no shared input state"
fcitx_config="$TMP/fcitx-config/home/.config/fcitx5/config"
mkdir -p "${fcitx_config%/*}"
printf '[Hotkey/TriggerKeys]\n0=F9\n\n[Behavior]\nActiveByDefault=True\n' >"$fcitx_config"
run env TOM_PATH="$PROJECT_ROOT" python3 - "$PROJECT_ROOT/default/input-methods" "${fcitx_config%/*}/.." <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import configure
configure.defaults(Path(sys.argv[2]))
PY
assert_contains "$(cat "$fcitx_config")" "ShareInputState=All" "an existing Behavior section gains the shared state"
assert_contains "$(cat "$fcitx_config")" "ActiveByDefault=True" "its other keys stay"
assert_contains "$(cat "$fcitx_config")" "0=F9" "and its shortcuts stay"
printf '[Behavior]\nShareInputState=None\n' >"$fcitx_config"
run env TOM_PATH="$PROJECT_ROOT" python3 - "$PROJECT_ROOT/default/input-methods" "${fcitx_config%/*}/.." <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import configure
configure.defaults(Path(sys.argv[2]))
PY
assert_eq "$(grep -c '^ShareInputState=' "$fcitx_config")" 1 "one ShareInputState stays"
assert_contains "$(cat "$fcitx_config")" "ShareInputState=None" "and an explicit value is preserved"
pass "existing fcitx configs get ShareInputState=All while explicit values stay"

# --- the picker's window -----------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "the picker's window against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
else
  for mode in single cancel multiple; do
    mkdir -p "$TMP/qml-$mode/home"
    env -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$TMP/qml-$mode/home" TOM_PATH="$PROJECT_ROOT" PYTHONDONTWRITEBYTECODE=1 \
      TOM_TEST_MULTIPLE="$([[ $mode != multiple ]] || echo 1)" TOM_TEST_CANCEL="$([[ $mode != cancel ]] || echo 1)" \
      "$PYTHON" shell/tests/menu_select.py "$PROJECT_ROOT" "$TMP/qml-$mode" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} || fail "the picker's window: $mode"
  done
  pass "the picker's window works"
fi

echo
echo "S0 session helper checks passed."
