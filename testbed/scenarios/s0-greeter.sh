#!/bin/bash
# S0 (graphical login) — config/hypr/greeter.sh with stand-ins for its programs:
# every failure must end at the text login. Where PySide6 is available, the
# login itself runs against stubs. Neither proves anything about greetd or PAM.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/run" "$TMP/home" "$TMP/data"

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }
script=config/hypr/greeter.sh
session_script=config/hypr/greeter-session.sh
fixture="$PROJECT_ROOT/testbed/fixtures/session/defaults.json"
assert_file "$fixture"
python3 -m json.tool "$fixture" >/dev/null || fail "session fixture is not valid JSON"
for shell_script in "$script" "$session_script"; do
  bash -n "$shell_script"
  if command -v shellcheck >/dev/null; then shellcheck --severity=warning "$shell_script"; fi
done

# --- the text login is behind everything ---------------------------------------
program agreety <<<'#!/bin/bash
echo "text $*"'
program quickshell <<EOL
#!/bin/bash
echo "\$2 \$(cat "\$XDG_CONFIG_HOME/tom/language.conf" 2>/dev/null)" >>"$TMP/asked"
exit "\$(cat "$TMP/answer")"
EOL
program hyprctl <<<'#!/bin/bash'
# Hyprland runs what greeter.lua starts.
program Hyprland <<EOL
#!/bin/bash
[[ \$1 == --config && -f \$2 ]] || exit 9
[[ ! -e "$TMP/crash" ]] || exit 1
bash "$PROJECT_ROOT/$script" ask
EOL
echo 0 >"$TMP/answer"
echo "quiet" >"$TMP/cmdline"
echo 'LANG="vi_VN.UTF-8"' >"$TMP/locale.conf"
greeter() {
  env -u TOM_PATH PATH="$TMP/bin:$PATH" HOME="$TMP/home" XDG_RUNTIME_DIR="${RUN-$TMP/run}" GREETD_SOCK="${SOCK-$TMP/sock}" \
    TOM_CMDLINE="$TMP/cmdline" TOM_LOCALE_CONF="$TMP/locale.conf" bash "$script" 2>/dev/null
}
assert_eq "$(greeter)" "" "after a login greetd goes on"
assert_eq "$(cat "$TMP/asked")" "$PROJECT_ROOT/shell/greeter.qml language=vi" "the login has the language of the system"
TEXT="text --cmd $PROJECT_ROOT/$session_script"
echo 1 >"$TMP/answer"
assert_eq "$(greeter)" "$TEXT" "a login screen that stops"
echo 0 >"$TMP/answer"
touch "$TMP/crash"
assert_eq "$(greeter)" "$TEXT" "a compositor that stops"
rm "$TMP/crash"
assert_eq "$(SOCK='' greeter)" "$TEXT" "without greetd"
assert_eq "$(RUN='' greeter)" "$TEXT" "without a runtime directory"
assert_eq "$(RUN="$TMP/none" greeter)" "$TEXT" "with a runtime directory that is missing"
echo "quiet tom.login=text splash" >"$TMP/cmdline"
assert_eq "$(greeter)" "$TEXT" "when the kernel command line asks for it"
printf '#!/bin/bash\necho "desktop ${XDG_SESSION_CLASS:-}"\n' >"$TMP/bin/session"
chmod +x "$TMP/bin/session"
auto() { TOM_SESSION="$TMP/bin/session" TOM_CMDLINE="$TMP/cmdline" bash "$script" auto; }
assert_eq "$(auto)" "" "the text login is also asked for after an automatic one"
echo "quiet" >"$TMP/cmdline"
assert_eq "$(auto)" "desktop user" "an automatic login starts the desktop at once with the user session class"
pass "the text login takes over"

# --- the UWSM session ------------------------------------------------------------
program systemd-cat <<'EOL'
#!/bin/bash
printf 'cat %s\n' "$*"
[[ $1 != --identifier=* ]] || shift
exec "$@"
EOL
program uwsm <<'EOL'
#!/bin/bash
printf 'uwsm %s class=%s\n' "$*" "${XDG_SESSION_CLASS:-}"
EOL
program start-hyprland <<<'#!/bin/bash
printf "direct %s\n" "$*"'
session() {
  env -u TOM_SESSION -u TOM_START_HYPRLAND PATH="$TMP/bin:/usr/bin:/bin" TOM_PATH="$PROJECT_ROOT" \
    /bin/bash "$PROJECT_ROOT/$session_script"
}
assert_eq "$(session)" $'cat --identifier=tom-session uwsm start -g -1 -e -D Hyprland hyprland.desktop\nuwsm start -g -1 -e -D Hyprland hyprland.desktop class=user' \
  "the session starts Hyprland through uwsm with the user session class"
assert_eq "$(env -u TOM_SESSION -u TOM_START_HYPRLAND PATH="$TMP/bin:/usr/bin:/bin" TOM_CMDLINE="$TMP/cmdline" \
  /bin/bash "$script" auto)" $'cat --identifier=tom-session uwsm start -g -1 -e -D Hyprland hyprland.desktop\nuwsm start -g -1 -e -D Hyprland hyprland.desktop class=user' \
  "autologin uses the same uwsm session"
mkdir -p "$TMP/no-cat"
cp "$TMP/bin/uwsm" "$TMP/no-cat/uwsm"
assert_eq "$(env -u TOM_SESSION -u TOM_START_HYPRLAND PATH="$TMP/no-cat" TOM_PATH="$PROJECT_ROOT" \
  /bin/bash "$PROJECT_ROOT/$session_script")" 'uwsm start -g -1 -e -D Hyprland hyprland.desktop class=user' \
  "without systemd-cat the session still starts through uwsm"
assert_eq "$(env -u TOM_SESSION PATH="$TMP/empty" TOM_START_HYPRLAND="$TMP/bin/start-hyprland" TOM_PATH="$PROJECT_ROOT" \
  /bin/bash "$PROJECT_ROOT/$session_script")" 'direct ' "without uwsm the session falls back to Hyprland"
pass "the desktop session runs through uwsm with its environment"

# --- the UWSM environment --------------------------------------------------------
mkdir -p "$TMP/envbin" "$TMP/home/.config/uwsm"
printf '#!/bin/bash\nexit 1\n' >"$TMP/envbin/tom-hw-amd-gfx6-8"
printf '#!/bin/bash\nexit 1\n' >"$TMP/envbin/tom-hibernation-encrypted"
printf '#!/bin/bash\nexit 0\n' >"$TMP/envbin/nvim"
chmod +x "$TMP/envbin/"*
env_check() {
  env -i HOME="$TMP/home" TOM_PATH="$PROJECT_ROOT" PATH="$TMP/envbin:/usr/bin:/bin" bash -c \
    '. "$1"; printf "%s|%s|%s|%s\n" "$TERMINAL" "$EDITOR" "$HYPRLAND_NO_RT" "$MESA_SHADER_CACHE_MAX_SIZE"' \
    _ "$PROJECT_ROOT/default/uwsm/env.d/10-tom"
}
assert_eq "$(env_check)" "xdg-terminal-exec|nvim|1|4G" \
  "the uwsm env file exports the Tom session defaults"
printf 'export TERMINAL=foot\n' >"$TMP/home/.config/uwsm/default"
env_override() {
  env -i HOME="$TMP/home" TOM_PATH="$PROJECT_ROOT" PATH="$TMP/envbin:/usr/bin:/bin" bash -c \
    '. "$1"; printf "%s\n" "$TERMINAL"' _ "$PROJECT_ROOT/default/uwsm/env.d/10-tom"
}
assert_eq "$(env_override)" "foot" "the user uwsm override wins"
rm "$TMP/home/.config/uwsm/default"
pass "the uwsm environment carries Tom's session defaults and user overrides"

# --- the automatic login ----------------------------------------------------------
system="$TMP/system"
mkdir -p "$system/etc/greetd" "$system/etc/tom"
echo 'ada:x:1000:1000::/home/ada:/usr/bin/zsh' >"$system/etc/passwd"
python3 -B - "$PROJECT_ROOT/lib/tom" "$system/etc/greetd/config.toml" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import root_build
Path(sys.argv[2]).write_text(root_build.GREETD_CONFIG)
Path(sys.argv[2] + ".auto").write_text(root_build.GREETD_CONFIG + root_build.GREETD_AUTOLOGIN.format(user="ada"))
PY
cp "$system/etc/greetd/config.toml" "$TMP/plain.toml"
mv "$system/etc/greetd/config.toml.auto" "$TMP/auto.toml"
autologin() { TOM_AUTOLOGIN_ROOT="$system" bin/tom-autologin "$@"; }
if [[ $(id -u) -ne 0 ]]; then
  assert_eq "$(autologin status)" "off" "asked for the password at first"
  assert_cmd_fails "not without encryption" autologin on ada
  touch "$system/encrypted"
  echo '{"luks": {"unlock": "tpm2"}}' >"$system/etc/tom/install.json"
  assert_cmd_fails "not where the TPM alone unlocks the disk" autologin on ada
  echo '{"luks": {"unlock": "tpm2-pin"}}' >"$system/etc/tom/install.json"
  assert_cmd_fails "not for somebody unknown" autologin on bob
  assert_cmd_fails "not for root" autologin on root
  cmp "$system/etc/greetd/config.toml" "$TMP/plain.toml" || fail "a refusal changed the login"
  autologin on ada >/dev/null
  assert_eq "$(autologin status)" "on: ada" "turned on"
  cmp "$system/etc/greetd/config.toml" "$TMP/auto.toml" || fail "the command and the installer differ"
  autologin on ada >/dev/null
  autologin off >/dev/null
  cmp "$system/etc/greetd/config.toml" "$TMP/plain.toml" || fail "turning it off leaves something"
  assert_eq "$(find "$system/etc/greetd" -name '.config*')" "" "no temporary files stay"
  pass "the automatic login can be turned on and off"
else
  skip "turning the automatic login on and off" "root does not use another system tree"
fi

# --- the configuration ----------------------------------------------------------
assert_contains "$(cat config/hypr/greeter.lua)" 'background_color = "rgb(000000)"' \
  "greeter background is pure black"
assert_not_contains "$(cat config/hypr/greeter.lua)" 'rgb(16161a)' "old greeter background is gone"
LUA=$(command -v lua || command -v luajit || true)
if [[ -n $LUA ]]; then
  # shellcheck disable=SC2016 # Lua
  echo 'local count = 0 for _ in pairs(record.binds) do count = count + 1 end
record.events["hyprland.start"]() print(count, record.commands[1])' >"$TMP/script.lua"
  assert_eq "$(TOM_PATH="$PROJECT_ROOT" "$LUA" config/hypr/tests/hl.lua config/hypr/greeter.lua "$TMP/script.lua")" \
    "0	bash '$PROJECT_ROOT/$script' ask" "nothing can be pressed but the login"
  # shellcheck disable=SC2016 # Lua
  echo 'print(record.config["misc.background_color"])' >"$TMP/background.lua"
  assert_eq "$(TOM_PATH="$PROJECT_ROOT" "$LUA" config/hypr/tests/hl.lua config/hypr/greeter.lua "$TMP/background.lua")" \
    "rgb(000000)" "the login background is black"
  pass "login configuration"
else
  skip "login configuration" "no Lua interpreter"
fi

# --- the login --------------------------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "login against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi
program getent <<<'#!/bin/bash
echo "root:x:0:0::/root:/bin/bash"
echo "bob:x:1001:1001::/home/bob:/usr/bin/zsh"
echo "ada:x:1000:1000:Ada Lovelace,,,:/home/ada:/bin/bash"
echo "builder:x:1002:1002::/:/usr/bin/nologin"
echo "nobody:x:65534:65534::/:/usr/bin/bash"'
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT \
  HOME="$TMP/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_RUNTIME_DIR="$TMP/run" \
  TOM_PATH="$PROJECT_ROOT" PATH="$TMP/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/greeter.py "$PROJECT_ROOT" "$TMP" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} || fail "login against stubs"
pass "s0-greeter"
