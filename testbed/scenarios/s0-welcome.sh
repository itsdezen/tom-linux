#!/bin/bash
# S0 (welcome) — the record and its commands, the rules of the steps, and,
# where PySide6 is available, the whole welcome against stubs with the real tom.
# TOM_QML_PYTHON and TOM_QML_SHOTS work as in s0-shell-qml.sh.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/bin" "$TMP/answers" "$TMP/data/applications"

bash -n bin/tom-welcome
bash -n bin/tom-welcome-record
bash -n bin/tom-welcome-tools
bash -n bin/tom-region-timezone
bash -n bin/tom-region-locale
bash -n lib/tom/welcome.sh
if command -v shellcheck >/dev/null; then
  shellcheck --severity=warning -x bin/tom-welcome bin/tom-welcome-record bin/tom-welcome-tools bin/tom-region-timezone bin/tom-region-locale lib/tom/welcome.sh
fi

# The time-zone helper refuses bad input and reports missing tools cleanly.
mkdir -p "$TMP/helper-bin"
ln -s "$(command -v dirname)" "$TMP/helper-bin/dirname"
assert_cmd_fails "the time-zone helper refuses an invalid zone" \
  env PATH="$TMP/helper-bin" bin/tom-region-timezone ../bad
set +e
PATH="$TMP/helper-bin" bin/tom-region-timezone UTC >"$TMP/helper-out" 2>"$TMP/helper-err"
helper_rc=$?
set -e
if [[ $(id -u) -eq 0 ]]; then
  assert_eq "$helper_rc" 5 "the time-zone helper reports missing timedatectl"
  assert_contains "$(cat "$TMP/helper-err")" "timedatectl" "and says what is missing"
else
  assert_eq "$helper_rc" 4 "the time-zone helper reports missing pkexec"
  assert_contains "$(cat "$TMP/helper-err")" "pkexec" "and says what is missing"
fi

program() { cat >"$TMP/bin/$1" && chmod +x "$TMP/bin/$1"; }
welcome() {
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT HOME="$TMP/home" PATH="$TMP/bin:$PATH" bin/tom welcome "$@"
}
RECORD=$TMP/home/.local/state/tom/welcome.json

# --- the record ----------------------------------------------------------------
welcome record started network
assert_eq "$(jq -c 'del(.changed_at)' "$RECORD")" '{"state":"started","step":"network"}' "the record"
assert_eq "$(jq -r '.changed_at | test("^[0-9-]+T[0-9:]+Z$")' "$RECORD")" true "its time"
before=$(cat "$RECORD")
assert_cmd_fails "an unknown state is refused" welcome record finished
assert_cmd_fails "a step is a plain word" welcome record started '../x'
assert_cmd_fails "a state is needed" welcome record
assert_eq "$(cat "$RECORD")" "$before" "a refused change"
welcome record "done"
assert_eq "$(jq -c 'del(.changed_at)' "$RECORD")" '{"state":"done"}' "a prepared account"
[[ $(find "${RECORD%/*}" -type f | wc -l) -eq 1 ]] || fail "temporary files are left"

# --- the first-online template tools record and command ------------------------
TOOLS_RECORD=$TMP/home/.local/state/tom/welcome-tools.json
MOCK_PACKAGES="$TMP/mock-packages.txt"
tools() {
  env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT HOME="$TMP/home" \
    TOM_PACKAGE_BACKEND=mock TOM_MOCK_PACKAGES_FILE="$MOCK_PACKAGES" \
    PATH="$TMP/bin:$PATH" bin/tom welcome tools "$@"
}
assert_eq "$(tools --json | jq -r .state)" "pending" "without a tools record the guard is pending"
for package in btop neovim starship superfile tmux fzf zoxide fastfetch lazygit eza mise; do
  assert_eq "$(TOM_WELCOME_ARCH=aarch64 tools --json | jq -r --arg package "$package" '.missing | index($package) != null')" \
    "true" "template package $package is checked"
done
assert_eq "$(TOM_WELCOME_ARCH=x86_64 tools --json | jq -r '.packages | length')" "11" "the template manifest lists eleven packages on x86_64"
assert_eq "$(TOM_WELCOME_ARCH=aarch64 tools --json | jq -r '.packages | length')" "11" "eleven apply on aarch64"
printf 'neovim\n' >"$MOCK_PACKAGES"
assert_eq "$(TOM_WELCOME_ARCH=aarch64 tools --json | jq -r '.present == ["neovim"] and (.missing | index("neovim") == null)')" \
  "true" "installed template packages are not offered again"
assert_eq "$(tools record offered; jq -r '.state' "$TOOLS_RECORD")" "offered" "offered is recorded"
assert_eq "$(jq -r '.changed_at | test("^[0-9-]+T[0-9:]+Z$")' "$TOOLS_RECORD")" "true" "with its time"
before=$(cat "$TOOLS_RECORD")
assert_cmd_fails "an unknown tools state is refused" tools record finished
assert_eq "$(cat "$TOOLS_RECORD")" "$before" "a refused tools change"
assert_eq "$(TOM_WELCOME_ARCH=aarch64 tools --json | jq -r .state)" "offered" "the record is read back"
assert_eq "$(tools install --yes; jq -r '.state' "$TOOLS_RECORD")" "installed" "install records the finished state"
assert_eq "$(TOM_WELCOME_ARCH=aarch64 tools --json | jq -r '.missing == [] and .needs_install == false')" "true" \
  "install leaves nothing missing"
for package in btop neovim starship superfile tmux fzf zoxide fastfetch lazygit eza mise; do
  grep -qxF -- "$package" "$MOCK_PACKAGES" || fail "install did not add $package"
done
assert_eq "$(TOM_WELCOME_ARCH=aarch64 tools --json | jq -r '.state')" "installed" "the installed state is kept"
printf '{broken\n' >"$TOOLS_RECORD"
assert_eq "$(TOM_WELCOME_ARCH=aarch64 tools --json | jq -r '.state')" "complete" "a damaged tools record does not open again"
rm -f "$TOOLS_RECORD"
assert_eq "$(TOM_WELCOME_ARCH=aarch64 tools --json | jq -r '.state')" "pending" "removing the record returns to pending"
assert_contains "$(TOM_WELCOME_ARCH=aarch64 tools)" "state: pending" "human status"
pass "template tools status, record and explicit install work offline with the mock backend"

# --- the command ---------------------------------------------------------------
program quickshell <<<'#!/bin/bash
echo "$*" >>"$(dirname "$0")/../ipc"
[[ -e $(dirname "$0")/../answers/down ]] && exit 255
echo hello'
assert_eq "$(welcome)" "welcome: hello" "tom welcome"
assert_contains "$(cat "$TMP/ipc")" "call shell welcome" "it asks the running shell"
touch "$TMP/answers/down"
assert_cmd_fails "a missing shell is an error" welcome
assert_cmd_fails "arguments are refused" welcome now
assert_contains "$(bin/tom help)" "Open the welcome again" "tom help"

# --- the rules -----------------------------------------------------------------
if command -v node >/dev/null; then
  TOM_ROOT="$PROJECT_ROOT" node <<'EOL' || fail "welcome rules"
const assert = require("assert/strict")
const model = name => require(`${process.env.TOM_ROOT}/shell/models/${name}.js`)
const Welcome = model("WelcomeModel"), Surface = model("SurfaceModel"), Menu = model("MenuModel")
const bindings = JSON.stringify(require(`${process.env.TOM_ROOT}/config/hypr/keybindings.json`))

const opens = text => Welcome.opens(Welcome.record(text))
assert.equal(opens(""), true, "nobody has seen it")
assert.equal(opens('{"state": "started", "step": "tour"}'), true, "it was interrupted")
for (const text of ['{"state": "closed"}', '{"state": "done"}', "{oops", "[]", "null", '{"state": "constructor"}'])
  assert.equal(opens(text), false, `never again: ${text}`)
const first = text => Welcome.first(Welcome.record(text))
assert.equal(first('{"state": "closed", "step": "tour"}'), "tour", "it goes on where it was left")
assert.equal(first('{"state": "closed", "step": "gone"}'), "hello", "a step of another version")
assert.equal(first('{"state": "done", "step": "finish"}'), "hello", "whoever finished starts over")
assert.equal(Welcome.neighbor("hello", -1), "")
assert.equal(Welcome.neighbor("hello", 1), "region")
assert.equal(Welcome.neighbor("finish", 1), "")
for (const step of ["region", "network", "keyboard", "updates", "appearance", "tour"]) assert.ok(Welcome.index(step) > 0, step)
assert.deepEqual(Welcome.steps(null).map(s => s.id),
  ["hello", "region", "network", "keyboard", "updates", "appearance", "tour", "finish"], "all eight steps")
assert.equal(Welcome.steps(null)[1].title, "Language and region", "the region step has an English title")
assert.equal(Welcome.steps(null)[2].title, "Connect to the internet")
assert.equal(Welcome.neighbor("hello", 1), "region")
assert.equal(Welcome.neighbor("region", 1), "network")
assert.equal(Welcome.neighbor("network", 1), "keyboard")
assert.equal(Welcome.neighbor("keyboard", 1), "updates")
assert.equal(Welcome.neighbor("updates", 1), "appearance")
assert.equal(Welcome.neighbor("appearance", 1), "tour")
assert.equal(Welcome.neighbor("tour", 1), "finish")
assert.equal(Welcome.neighbor("finish", -1), "tour")
const look = Welcome.steps(null)[5]
assert.ok(!/style|classic|sleek/i.test(look.title + " " + look.summary), "the appearance step offers colors, not a style")
assert.deepEqual(Welcome.steps(null, true).map(s => s.id),
  ["hello", "region", "network", "tools", "keyboard", "updates", "appearance", "tour", "finish"],
  "the tools step comes after the network when needed")
assert.equal(Welcome.steps(null, true)[3].title, "Recommended tools", "the tools step has an English title")
assert.equal(Welcome.neighbor("network", 1, true), "tools")
assert.equal(Welcome.neighbor("tools", 1, true), "keyboard")
assert.equal(Welcome.neighbor("keyboard", -1, true), "tools")
assert.equal(Welcome.neighbor("network", 1), "keyboard", "without the tools step the order is unchanged")
assert.equal(Welcome.index("tools", true), 3)
assert.equal(Welcome.record('{"state": "started", "step": "tools"}').step, "tools", "a tools step is a known step")
assert.deepEqual(Welcome.toolsRecord(""), { state: "pending" }, "no tools record is pending")
for (const state of ["offered", "dismissed", "installed", "complete", "pending"])
  assert.equal(Welcome.toolsRecord(JSON.stringify({ state })).state, state, `tools state ${state}`)
for (const text of ["{oops", "[]", "null", '{"state": "constructor"}'])
  assert.equal(Welcome.toolsRecord(text).state, "complete", `damaged tools record: ${text}`)
assert.equal(Welcome.toolsGuard(Welcome.toolsRecord(""), 1, true), true, "first online with missing tools opens it")
assert.equal(Welcome.toolsGuard(Welcome.toolsRecord(""), 0, true), false, "nothing missing stays closed")
assert.equal(Welcome.toolsGuard(Welcome.toolsRecord(""), 1, false), false, "offline waits for a network")
assert.equal(Welcome.toolsGuard(Welcome.toolsRecord('{"state": "offered"}'), 1, true), false, "offered once")
assert.equal(Welcome.toolsGuard(Welcome.toolsRecord('{"state": "dismissed"}'), 1, true), false, "declined stays closed")
const fresh = Welcome.record(JSON.stringify({ state: "started", step: "hello", changed_at: "2026-12-29T00:00:00Z" }))
assert.equal(Welcome.opens(fresh), true, "a fresh install opens Welcome")
assert.equal(Welcome.first(fresh), "hello", "at the first step")
assert.equal("skipped" in fresh, false, "a plain record has no skipped list")
assert.ok(Welcome.index("appearance") > 0 && Welcome.index("keyboard") > 0, "appearance and keyboard stay editable")
for (const task of Welcome.TASKS) assert.ok(Surface.resolve(task.surface, { launcher: "list", notifications: { center: "action-center" } }), task.surface)
for (const id of Welcome.KEYS.concat(Welcome.TASKS.map(task => task.action))) assert.ok(bindings.includes(`"${id}"`), `no action ${id}`)

const state = { styles: [], themes: [], style: "", theme: "", sessionId: "" }
assert.equal(Menu.tree({ ...state, unwelcomed: true })[0].title, "Get Started")
assert.ok(!Menu.tree(state).some(item => item.title === "Get Started"), "only until it is finished")
assert.ok(Menu.find(Menu.tree(state), "welcome").run.welcome, "Help keeps it")
EOL
  pass "welcome rules"
else
  skip "welcome rules" "node not found"
fi

# --- run -----------------------------------------------------------------------
PYTHON=${TOM_QML_PYTHON:-python3}
if ! "$PYTHON" -c 'import PySide6.QtQuick' 2>/dev/null; then
  skip "the welcome against stubs" "needs a Python with PySide6, see TOM_QML_PYTHON"
  exit 0
fi
program checkupdates <<EOF2
#!/bin/bash
echo checkupdates >>"$TMP/calls"
cat "$TMP/answers/checkupdates"
EOF2
program pacman <<EOF2
#!/bin/bash
if [[ \${1:-} == "-Q" ]]; then printf 'linux 7.4-1\n'; exit 0; fi
exit 1
EOF2
program timedatectl <<EOF2
#!/bin/bash
case "\${1:-}" in
  list-timezones) printf 'UTC\nAsia/Ho_Chi_Minh\nEurope/Paris\n' ;;
  show) cat "$TMP/answers/timezone" 2>/dev/null || echo UTC ;;
  set-timezone) printf '%s\n' "\$2" >"$TMP/answers/timezone"; printf '%s\n' "\$*" >>"$TMP/timezone-calls" ;;
  *) exit 1 ;;
esac
EOF2
program pkexec <<EOF2
#!/bin/bash
printf '%s\n' "\$*" >>"$TMP/pkexec-calls"
if [[ -e "$TMP/answers/timezone-fail" ]]; then
  echo "Error executing command as another user: Request dismissed" >&2
  exit 126
fi
zone="\${!#}"
timedatectl set-timezone "\$zone"
EOF2
printf 'UTC\n' >"$TMP/answers/timezone"
mkdir -p "$TMP/run/home"
cat >"$TMP/evdev.lst" <<'EOF2'
! layout
  us              English (US)
  de              German
! variant
  dvorak          us: English (Dvorak)
  nodeadkeys      de: German (no dead keys)
  mac             de: German (Macintosh)
! option
  grp             Switching to another layout
EOF2
[[ -z ${TOM_QML_SHOTS:-} ]] || mkdir -p "$TOM_QML_SHOTS"
ln -s ../bin ../answers "$TMP/run/"
jq -r '.packages[].package' "$PROJECT_ROOT/config/tom/template-packages.json" >"$TMP/mock-packages-qml.txt"
env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TOM_TARGET_ROOT TOM_TEST_WELCOME=1 \
  HOME="$TMP/run/home" XDG_DATA_HOME="$TMP/data" XDG_DATA_DIRS="$TMP/none" XDG_RUNTIME_DIR="$TMP" TOM_XKB_RULES="$TMP/evdev.lst" TOM_REGION_ROOT="$TMP/system" \
  TOM_PACKAGE_BACKEND=mock TOM_MOCK_PACKAGES_FILE="$TMP/mock-packages-qml.txt" \
  TOM_PATH="$PROJECT_ROOT" PATH="$TMP/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 \
  "$PYTHON" shell/tests/welcome.py "$PROJECT_ROOT" "$TMP/run" ${TOM_QML_SHOTS:+"$TOM_QML_SHOTS"} ||
  fail "the welcome against stubs"
[[ $(wc -l <"$TMP/calls") -eq 1 ]] || fail "the package servers are asked once, when told to"


pass "s0-welcome"
