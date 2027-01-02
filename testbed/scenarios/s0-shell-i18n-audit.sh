#!/bin/bash
# S0 (shell i18n audit) — guard against new hardcoded user-facing literals in
# shell/ and styles/ QML/JS, check the M1S19 catalog keys are complete in
# English and Vietnamese, exercise the translated Node models, and keep
# docs/i18n-shell.md and docs/architecture.md accurate. No PySide6 needed.

set -euo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
cd "$PROJECT_ROOT"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for file in \
  shell/i18n/en.json shell/i18n/vi.json shell/i18n/shell-i18n.py \
  shell/models/HelpModel.js shell/models/NotificationModel.js \
  shell/services/Notifications.qml; do
  assert_file "$PROJECT_ROOT/$file"
done

# --- literal scanner -----------------------------------------------------------
# Comments are stripped, arguments of the translator and its model helpers are
# ignored, and remaining single-line string literals in shell/ and styles/
# QML/JS must either look technical or be listed here with a reason.
cat >"$TMP/audit.py" <<'PY'
import re
import sys
from pathlib import Path

ROOT = Path(sys.argv[1])


def strip_comments(text):
    """Remove // and /* */ comments while respecting strings and regexes."""
    out = []
    i = 0
    n = len(text)
    quote = None
    escaped = False
    prev = ""
    while i < n:
        c = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if quote:
            out.append(c)
            if escaped:
                escaped = False
            elif c == "\\":
                escaped = True
            elif c == quote:
                quote = None
                prev = "str"
            i += 1
            continue
        if c in "\"'`":
            quote = c
            out.append(c)
            prev = "str"
            i += 1
            continue
        if c == "/" and nxt == "/":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if c == "/" and nxt == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                if text[i] == "\n":
                    out.append("\n")
                i += 1
            i += 2
            continue
        if c == "/" and prev in (
            "", "(", "[", "{", ",", ";", ":", "=", "!", "&", "|", "?", "+",
            "-", "*", "%", "<", ">", "~", "^", "=>", "return", "case", "throw",
            "typeof", "in", "of",
        ):
            j = i + 1
            in_class = False
            esc = False
            while j < n:
                ch = text[j]
                if esc:
                    esc = False
                elif ch == "\\":
                    esc = True
                elif ch == "[":
                    in_class = True
                elif ch == "]":
                    in_class = False
                elif ch == "/" and not in_class:
                    j += 1
                    break
                elif ch == "\n":
                    break
                j += 1
            out.append(" " * (j - i))
            i = j
            prev = "regex"
            continue
        if c.isspace():
            out.append(c)
            i += 1
            continue
        if c.isalpha() or c in "_$":
            match = re.match(r"[A-Za-z_$][\w$]*", text[i:])
            word = match.group(0)
            out.append(word)
            i += len(word)
            prev = word
            continue
        if c.isdigit():
            match = re.match(r"[0-9][0-9a-fA-Fx_.]*", text[i:])
            word = match.group(0)
            out.append(word)
            i += len(word)
            prev = "num"
            continue
        out.append(c)
        i += 1
        if not c.isspace():
            prev = c
    return "".join(out)


CALL_RE = re.compile(
    r"(?:\b[A-Za-z_$][\w$]*\.)*t\s*\(|"
    r"\b(?:msg|describe|pluralWord|named|lines|title|unit|localize)\s*\("
)


def strip_translated_calls(text):
    """Blank out translator/helper calls so their keys and fallbacks are ignored."""
    out = list(text)
    for match in list(CALL_RE.finditer(text)):
        i = match.end()
        depth = 1
        quote = None
        escaped = False
        while i < len(text) and depth:
            c = text[i]
            if quote:
                if escaped:
                    escaped = False
                elif c == "\\":
                    escaped = True
                elif c == quote:
                    quote = None
            else:
                if c in "\"'`":
                    quote = c
                elif c == "(":
                    depth += 1
                elif c == ")":
                    depth -= 1
            i += 1
        for j in range(match.start(), i):
            if out[j] != "\n":
                out[j] = " "
    return "".join(out)


GENERIC = [
    (re.compile(r"^tom: "), "console diagnostic"),
    (re.compile(r"^--(?:what|mode|who|why|app-name|urgency)="), "systemd-inhibit or notify-send argument"),
    (re.compile(r"^(?:HOME|USER|TOM_PATH|XDG_[A-Z_]+|HYPRLAND_INSTANCE_SIGNATURE|WAYLAND_DISPLAY)$"),
     "environment variable name"),
]
SCRIPT_PREFIXES = (
    "for name in brightnessctl ", "cat /sys/class/leds", "getent passwd ",
    "for file in ~/", "[[ -f $file ",
)

ALLOW = {}


def allow(path, reason, values):
    for value in values:
        ALLOW.setdefault(path, {})[value] = reason


allow("shell/catalog/AppPage.qml", "CLI command prefix shown for power users", ["tom modules plan "])
allow("shell/services/Bluetooth.qml", "bluetoothctl agent capability name", ["KeyboardDisplay"])
allow("shell/services/Capture.qml", "shell script and its answer", [
    'for name in grim slurp wl-copy hyprpicker tesseract wf-recorder; do command -v \\"$name\\" >/dev/null && echo \\"$name\\"; done; :',
    "recording ",
])
allow("shell/services/Clipboard.qml", "shell script", ["command -v cliphist && command -v wl-paste"])
allow("shell/services/Config.qml", "console diagnostics", [
    "tom: shell.json is not valid JSON, using defaults",
    "tom: not saving dock pins: fix the JSON in",
])
allow("shell/services/Lock.qml", "hyprctl dispatch argument", ['hl.dsp.dpms({ action = \\"disable\\" })'])
allow("shell/services/Greeter.qml", "shell script", ["cat /sys/class/leds/*::capslock/brightness 2>/dev/null; :"])
allow("shell/services/LoginEvents.qml", "systemd-inhibit arguments", [
    "--what=sleep", "--mode=delay", "--who=Tom", "--why=Lock the screen before sleep",
])
allow("shell/services/Notifications.qml", "notify-send arguments", ["--app-name=Tom", "--urgency="])
allow("shell/settings/SettingRow.qml", "an example of a color code", ["#4a7fc1"])
allow("shell/settings/ShortcutRow.qml", "objectName test hooks", ["remove ", "add ", "reset "])
allow("shell/settings/UpdateSection.qml", "brand name", ["Tom"])
allow("shell/menu-select.qml", "environment variable names", ["TOM_MENU_SELECT", "TOM_MENU_SELECT_RESULT"])
allow("shell/shell.qml", "surface tracking tags and console diagnostic", [
    "help ", "welcome ", "tom: cannot load style",
])
allow("shell/ui/BarItems.qml", "console diagnostic", ["tom: unknown bar item"])
allow("shell/ui/KeyCap.qml", "key token for a literal plus", ["+Plus"])
allow("shell/ui/LockScreen.qml", "Qt time format pattern", ["HH:mm"])
allow("shell/ui/SearchField.qml", "default placeholder sentinel localized by SearchPanel", ["Search"])
allow("shell/ui/SearchPanel.qml", "placeholder sentinel and list section property", [
    "Search", "modelData.group",
])
allow("shell/ui/AppIcon.qml", "desktop application ids used to choose Tom system icons", ["org.gnome.Nautilus"])
allow("shell/welcome/UpdateStep.qml", "CLI command copied to the terminal", ["tom update apply"])
allow("shell/models/RegionModel.js", "IANA time zone ids and fallback list", [
    "UTC", "Asia/Ho_Chi_Minh", "Asia/Bangkok", "Asia/Singapore", "Asia/Tokyo", "Asia/Seoul",
    "Asia/Shanghai", "Asia/Kolkata", "Asia/Dubai", "Europe/London", "Europe/Paris", "Europe/Berlin",
    "Europe/Madrid", "Europe/Rome", "Europe/Moscow", "Africa/Cairo", "Africa/Johannesburg",
    "America/New_York", "America/Chicago", "America/Denver", "America/Los_Angeles",
    "America/Sao_Paulo", "Australia/Sydney", "Pacific/Auckland",
])
allow("shell/services/Region.qml", "timedatectl option, process diagnostics, environment and paths", [
    "--property=Timezone", "exit ", "UTC", "TOM_REGION_ROOT", "TOM_XKB_RULES", "/usr/share/X11/xkb/rules/evdev.lst",
])
allow("shell/models/DisplayModel.js", "unit", [" Hz"])
allow("shell/services/Displays.qml", "process diagnostics", ["exit "])
allow("shell/settings/DisplaySection.qml", "test objectName prefixes", ["display-size=", "display-rate="])
allow("shell/settings/ZoneRow.qml", "test objectName prefix", ["timezone="])
allow("shell/ui/OptionList.qml", "test objectName prefix", ["option="])
allow("shell/ui/OptionPicker.qml", "test objectName prefix", ["option="])

allow("shell/models/IconModel.js", "icon name", ["org.gnome.Nautilus"])
allow("shell/models/AppModel.js", "Unicode normalization form", ["NFD"])
allow("shell/models/AppModel.js", "launcher filter compatibility alias", ["padApps"])
allow("shell/models/CatalogModel.js", "English category title fallback for shell.catalog.category_*", [
    "Internet", "Office", "Graphics", "Sound & Video", "Games", "Development",
    "Utilities", "System", "Accessibility", "Other", "Hardware", "Desktop",
    "Work", "Network", "Security", "Language",
])
allow("shell/models/CatalogModel.js", "English fallback fragment or plural template translated through shell.catalog.*", [
    "{count}", "Install", "Add", "Remove", "Repair", "Install ", "Update ",
    "Remove ", "Installs", "Updates", "Removes", "Installing ", "Adding ",
    "Repairing ", "Removing ", " of ",
])
allow("shell/models/DockModel.js", "freedesktop desktop category ids", [
    "FileManager", "WebBrowser", "TerminalEmulator", "Settings",
])
allow("shell/models/AppModel.js", "freedesktop desktop category id", ["TerminalEmulator"])
allow("shell/models/HelpModel.js", "brand name in diagnostics system line", ["Tom "])
allow("shell/models/I18nModel.js", "native language names and developer validation diagnostics", [
    "English", "Tiếng Việt",
    ": English catalog is not valid JSON", " catalog is not valid JSON",
    "/en.json: format/locale invalid", ".json: format/locale invalid",
    "/en.json: invalid key ", "/en.json: key outside ", "/en.json: empty string ",
    "/en.json: malformed placeholder in ",
    ".json: invalid key ", ".json: key outside ", ".json: empty string ",
    ".json: malformed placeholder in ", ".json: placeholders differ for ",
    ".json: unknown key ", "en-US", "vi-VN",
])
allow("shell/services/InputSources.qml", "default keyboard label and helper subcommand", [
    "English (US)", "watch",
])
allow("shell/settings/InputSourcesSection.qml", "test objectName prefix", ["input-source="])
allow("shell/models/LockModel.js", "canonical English state messages mapped to shell.lock.*", [
    "The password could not be checked. Try again.",
    "Too many wrong passwords.", "Incorrect password.",
])
allow("shell/models/ManualModel.js", "rich text entities and tags around escaped manual text", [
    "&amp;", "&lt;", "&gt;", "&quot;", "</span>", "<span style=\\\"font-family:'",
    "<a href=\\\"#", "\\\" style=\\\"color:",
])
allow("shell/models/MenuModel.js", "English search keywords for menu actions", ["power off", "sign out"])
allow("shell/models/NetworkModel.js", "English source fallback passed to msg for shell.network.*", [
    "Open", "Secured", "Work or school", "Weak signal", "Fair signal",
    "Good signal", "Strong signal",
])
allow("shell/models/StateModel.js", "date format pattern", ["ddd d MMM  HH:mm"])
allow("shell/models/StatusModel.js", "duration units kept as h/min", [" min", " h "])
allow("shell/services/Controls.qml", "device name pattern for brightnessctl", ["*kbd_backlight*"])
allow("shell/models/WindowModel.js", "request to the compositor", [
    'window = \\"address:0x',
    'hl.dsp.window.close({ ',
    'hl.dsp.window.move({ workspace = \\"special:minimized\\", follow = false, ',
    'hl.dsp.focus({ ',
    'hl.dsp.window.fullscreen({ mode = \\"maximized\\", ',
    'hl.dsp.window.fullscreen({ mode = \\"fullscreen\\", ',
    'hl.dsp.window.float({ action = \\"toggle\\", ',
    'hl.dsp.window.pin({ ',
    'hl.dsp.window.resize({ x = ',
    'hl.dsp.window.move({ x = ',
    'hl.dsp.window.move({ direction = \\"',
    'hl.dsp.window.move({ workspace = \\"',
    '\\", follow = false, ',
    'hl.dsp.window.move({ monitor = ',
])
allow("shell/services/Workspaces.qml", "request to the compositor", ['hl.dsp.focus({ workspace = \\"', 'hl.dsp.focus({ monitor = '])
allow("shell/models/SystemModel.js", "binary size unit suffixes", ["KiB", "MiB", "GiB", "TiB"])
allow("shell/models/WelcomeModel.js", "English source constants passed to msg for shell.welcome.*", [
    "Welcome to Tom",
    "A few choices, then the desktop is yours. All of them can be changed later in Settings.",
    "Connect to the internet",
    "Tom also works without. You need it for updates and new apps.",
    "Check for updates", "Tom looks for updates only when you ask.",
    "Language and region", "The language, locale and time zone. Changes show at once.",
    "Choose a look", "Light, dark and accent color. Changes show at once.",
    "Set up your keyboard", "The layout, variant and where the Super key is.",
    "Try the desktop", "Press the keys, or choose Show me. Escape brings you back.",
    "You are ready", "Where to look when you want to know more.",
    "Recommended tools", "Install the tools that match the files Tom put in your home folder.",
    "Find and open apps", "Also does sums and finds settings.",
    "Open the system menu", "Settings, help, lock and shut down.",
    "Open the Action Center", "Wi-Fi, sound, brightness and notifications.",
    "See every shortcut", "The list always shows your own keys.",
])

KEY_LABELS = {
    "Super", "Ctrl", "Alt", "Shift", "Escape", "Tab", "Backspace", "Enter",
    "Insert", "Delete", "Print", "Home", "End", "Left", "Up", "Right", "Down",
    "PageUp", "PageDown", "VolumeDown", "VolumeMute", "VolumeUp", "MediaPlay",
    "MediaPrevious", "MediaNext", "MediaPause", "BrightnessUp", "BrightnessDown", "KeyboardLight", "KeyboardLightUp", "KeyboardLightDown",
    "TouchpadToggle", "TouchpadOn", "TouchpadOff",
    "MicrophoneMute", "PowerButton", "Space", "Plus",
}
for path in ("shell/models/ShortcutEditorModel.js", "shell/welcome/KeyboardStep.qml"):
    allow(path, "keyboard key name or modifier label", KEY_LABELS)

allow("shell/models/NotificationModel.js", "escapes in the text of notifications", {"&lt;", "&gt;", "&quot;", "&apos;", "&#39;", "&amp;"})
allow("shell/models/ShortcutEditorModel.js", "the reasons `tom keyboard list` gives, to be recognized", {"Belongs to the apps", "Change it in the file"})
allow("shell/models/CatalogModel.js", "the names `tom modules` gives, to be recognized", {"Your modules", "One of your modules"})
allow("shell/ui/NotificationCard.qml", "the shell's own sender name", {"Tom"})


def allowed(path, value):
    if path == "shell/models/LockModel.js" and value.startswith(": org.freedesktop.login1.Session."):
        return "logind session event prefix"
    if path in ("shell/services/Controls.qml", "shell/services/Lock.qml") and value.startswith(SCRIPT_PREFIXES):
        return "embedded shell command"
    for regex, reason in GENERIC:
        if regex.search(value):
            return reason
    return ALLOW.get(path, {}).get(value)


def scan_file(path, rel):
    text = strip_translated_calls(strip_comments(path.read_text(encoding="utf-8")))
    found = []
    for lineno, line in enumerate(text.splitlines(), 1):
        for match in re.finditer(r'"((?:[^"\\]|\\.)*)"', line):
            value = match.group(1)
            if not re.search(r"[A-Za-z]{2}", value):
                continue
            if " " not in value and re.match(r"^[a-z0-9_./:%+\\-]+$", value):
                continue
            if re.fullmatch(r"(?:\.\.?/|/)?[\w./-]+\.(?:js|qml)", value):
                continue
            if allowed(rel, value) is None:
                found.append((rel, lineno, value))
    return found


files = []
for root in ("shell", "styles"):
    directory = ROOT / root
    if not directory.is_dir():
        continue
    for path in sorted(directory.rglob("*")):
        if path.suffix not in (".qml", ".js"):
            continue
        if any(part in ("tests", "stubs", "i18n") for part in path.parts):
            continue
        if path.name == "Glyphs.js":
            continue
        files.append((path, path.relative_to(ROOT).as_posix()))

violations = []
for path, rel in files:
    violations.extend(scan_file(path, rel))

if violations:
    for rel, lineno, value in violations:
        print(f"{rel}:{lineno}: {value!r} is not translated and not allowlisted")
    sys.exit(1)
print(f"ok - shell audit scanned {len(files)} QML/JS files with no unallowlisted user-facing literals")
PY

if ! out=$(python3 "$TMP/audit.py" "$PROJECT_ROOT" 2>&1); then
  printf '%s\n' "$out" >&2
  fail "hardcoded user-facing literals found (translate them or allowlist with a reason)"
fi
assert_contains "$out" "ok - shell audit scanned" "literal audit"

# self-test: comments are ignored, localized calls pass, a hardcoded property fails
mkdir -p "$TMP/probe/shell"
cat >"$TMP/probe/shell/Probe.qml" <<'QML'
import QtQuick
Item {
  // "Commented out text must be ignored"
  /* "Block comment must be ignored" */
  property string good: root.shell.i18n.t("shell.common.search", {}, "Search")
  property string bad: "Hello there"
}
QML
if out=$(python3 "$TMP/audit.py" "$TMP/probe" 2>&1); then
  fail "the audit scanner must flag a new hardcoded literal"
fi
assert_contains "$out" "'Hello there'" "audit scanner flags hardcoded literal"
assert_not_contains "$out" "Commented out" "audit scanner ignores line comments"
assert_not_contains "$out" "Block comment" "audit scanner ignores block comments"
assert_not_contains "$out" "shell.common.search" "audit scanner ignores translator fallbacks"
cat >"$TMP/probe/shell/Probe.qml" <<'QML'
import QtQuick
Item {
  // "Commented out text is ignored"
  property string good: root.shell.i18n.t("shell.common.search", {}, "Search")
}
QML
out=$(python3 "$TMP/audit.py" "$TMP/probe" 2>&1)
assert_contains "$out" "ok - shell audit scanned 1 QML/JS files" "audit scanner clean probe"
pass "audit scanner strips comments and translator calls, flags new literals and honors allowlist reasons"

# --- catalogs: schema, completeness and the M1S19 keys -------------------------
python3 shell/i18n/shell-i18n.py validate >"$TMP/validate"
assert_contains "$(cat "$TMP/validate")" "ok - shell catalogs validate" "shell catalogs validate"
python3 shell/i18n/shell-i18n.py missing --locale vi >"$TMP/missing" ||
  fail "Vietnamese shell catalog has missing keys"
[[ ! -s $TMP/missing ]] || fail "Vietnamese shell catalog is missing: $(cat "$TMP/missing")"
assert_eq "$(jq -r '.strings | (keys_unsorted == keys)' shell/i18n/en.json)" true "English shell keys are sorted"
assert_eq "$(jq -r '.strings | (keys_unsorted == keys)' shell/i18n/vi.json)" true "Vietnamese shell keys are sorted"

python3 - <<'PY'
import json
import sys
from pathlib import Path

en = json.loads(Path("shell/i18n/en.json").read_text(encoding="utf-8"))["strings"]
vi = json.loads(Path("shell/i18n/vi.json").read_text(encoding="utf-8"))["strings"]
new_keys = """
shell.bluetooth.answer_passkey
shell.bluetooth.answer_pin
shell.bluetooth.choose_output
shell.bluetooth.code
shell.bluetooth.connected
shell.bluetooth.connected_battery
shell.bluetooth.connecting
shell.bluetooth.device_unnamed
shell.bluetooth.disconnect
shell.bluetooth.disconnecting
shell.bluetooth.failure_connect
shell.bluetooth.failure_pair
shell.bluetooth.new_devices
shell.bluetooth.no
shell.bluetooth.not_connected
shell.bluetooth.pair
shell.bluetooth.pairing_with
shell.bluetooth.question_accept
shell.bluetooth.question_confirm
shell.bluetooth.question_passkey
shell.bluetooth.question_pin
shell.bluetooth.question_show
shell.bluetooth.yes
shell.calendar.next_month
shell.calendar.previous_month
shell.calendar.today
shell.catalog.open_named
shell.catalog.power_user_app
shell.common.remove
shell.help.kernel_value
shell.help.recent_changes
shell.help.recent_changes_more
shell.media.next_track
shell.media.pause
shell.media.play
shell.media.previous_track
shell.media.unknown_title
shell.network.connect
shell.network.connected
shell.network.connecting
shell.network.disconnect
shell.network.enter_name
shell.network.enterprise
shell.network.failure_generic
shell.network.failure_missing
shell.network.failure_password
shell.network.failure_saved
shell.network.failure_unsupported
shell.network.join_busy
shell.network.join_hidden
shell.network.join_hidden_ellipsis
shell.network.network_name
shell.network.open
shell.network.password
shell.network.password_for
shell.network.password_line
shell.network.password_long
shell.network.password_optional
shell.network.password_short
shell.network.remember
shell.network.saved_enterprise
shell.network.saved_open
shell.network.saved_secured
shell.network.secured
shell.network.signal_fair
shell.network.signal_good
shell.network.signal_strong
shell.network.signal_weak
shell.notifications.other
shell.permission.checking
shell.permission.password
shell.permission.password_of
shell.permission.wrong
shell.power.balanced
shell.power.balanced_detail
shell.power.performance
shell.power.performance_detail
shell.power.saver
shell.power.saver_detail
shell.search.group_actions
shell.search.group_apps
shell.search.group_calculator
shell.settings.delete_removes
shell.settings.recording_conflict
shell.settings.recording_escape
shell.settings.recording_new
shell.settings.recording_press_keys
shell.settings.recording_replace
shell.settings.shortcut_bad_key
shell.settings.shortcut_change_failed
shell.settings.shortcut_changed
shell.settings.shortcut_lost
shell.settings.shortcut_needs_modifier
shell.settings.shortcut_none
shell.settings.shortcuts_changed_disk
shell.settings.shortcuts_changed_disk_unsaved
shell.ui.forget
shell.ui.options_for
shell.ui.press_again_confirm
shell.ui.settings
shell.ui.show_password
shell.ui.update_one
shell.ui.updates_many
""".split()
missing = [key for key in new_keys if not en.get(key) or not vi.get(key)]
if missing:
    sys.exit("missing M1S19 keys in en/vi: " + ", ".join(missing))
if len(set(new_keys)) != len(new_keys):
    sys.exit("duplicate key in the M1S19 audit list")
removed_keys = [
    "shell.status.hours_minutes", "shell.status.minutes_only",
    "shell.settings.choice.appearance.motion.full", "shell.settings.choice.appearance.motion.reduced",
    "shell.settings.choice.appearance.motion.none",
    "shell.settings.section.effects.title", "shell.settings.section.shape.title",
    "shell.settings.setting.appearance.blur.summary", "shell.settings.setting.appearance.blur.title",
    "shell.settings.setting.appearance.motion.summary", "shell.settings.setting.appearance.motion.title",
    "shell.settings.setting.appearance.roundness.summary", "shell.settings.setting.appearance.roundness.title",
    "shell.settings.setting.appearance.shadows.summary", "shell.settings.setting.appearance.shadows.title",
    "shell.settings.setting.appearance.transparency.summary", "shell.settings.setting.appearance.transparency.title",
    "shell.settings.shape.extra", "shell.settings.shape.reset", "shell.settings.shape.round",
    "shell.settings.shape.slight", "shell.settings.shape.square",
    *[f"shell.settings.setting.appearance.radius.{group}.{field}"
      for group in ("control", "dock", "panel", "window")
      for field in ("default_label", "summary", "title")],
]
for removed in removed_keys:
    if removed in en or removed in vi:
        sys.exit(f"unused key is still shipped: {removed}")
if "shape" in en["shell.settings.page.appearance.summary"] or "hình dáng" in vi["shell.settings.page.appearance.summary"]:
    sys.exit("the Appearance summary still mentions removed shape controls")
if "package servers" in en["shell.settings.setting.updates.channel.pending"] or "máy chủ gói" in vi["shell.settings.setting.updates.channel.pending"]:
    sys.exit("the channel note still claims Tom has no package servers")
if "package servers" in en["shell.catalog.empty_catalog"] or "máy chủ gói" in vi["shell.catalog.empty_catalog"]:
    sys.exit("the empty catalog still claims Tom's package servers are not open")
print(f"ok - {len(new_keys)} M1S19 keys are present, non-empty and complete in en and vi")
PY
pass "M1S19 keys are complete in both catalogs"

assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.network.join_hidden --locale vi)" \
  "Tham gia mạng ẩn" "Wi-Fi hidden network label"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.network.password_for name=Home --locale vi)" \
  'Mật khẩu cho “Home”' "Wi-Fi password prompt"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.network.password_short --locale vi)" \
  "Mật khẩu Wi-Fi có ít nhất 8 ký tự." "Wi-Fi mismatch message"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.bluetooth.pairing_with name=Mouse --locale vi)" \
  'Đang ghép nối với “Mouse”' "Bluetooth pairing heading"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.power.saver --locale vi)" \
  "Tiết kiệm pin" "power mode name"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.search.group_actions --locale vi)" \
  "Hành động" "search group title"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.permission.wrong --locale vi)" \
  "Chưa đúng. Hãy thử lại." "permission prompt"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.settings.recording_replace old=Super+D title=Terminal --locale vi)" \
  'Thay Super+D cho "Terminal"' "shortcut recorder label"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.catalog.power_user_app package=inkscape action=install id=inkscape --locale vi)" \
  "Gói inkscape, hoặc tom catalog install inkscape" "power-user catalog hint"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.help.recent_changes count=2 day=2026-12-27 names=b,a --locale vi)" \
  "2 vào 2026-12-27: b,a" "recent package changes line"
assert_eq "$(python3 shell/i18n/shell-i18n.py t shell.notifications.other --locale vi)" \
  "Khác" "notification fallback group"
pass "new picker, recorder, help and notification keys translate with placeholders"

# --- Node models: translator threading and English fallback --------------------
if command -v node >/dev/null 2>&1; then
  TOM_ROOT="$PROJECT_ROOT" node <<'EOL'
const assert = require("assert/strict")
const fs = require("fs")
const root = process.env.TOM_ROOT
const model = name => require(`${root}/shell/models/${name}.js`)
const I18n = model("I18nModel")
const shellEn = fs.readFileSync(`${root}/shell/i18n/en.json`, "utf8")
const shellVi = fs.readFileSync(`${root}/shell/i18n/vi.json`, "utf8")
const vi = I18n.merge("{}", "{}", shellEn, shellVi)
const t = (key, values, fallback) => I18n.translate(vi, key, values, fallback)

const Network = model("NetworkModel"), Bluetooth = model("BluetoothModel")
const Permission = model("PermissionModel"), Search = model("SearchModel")
const ShortcutEditor = model("ShortcutEditorModel")
const Help = model("HelpModel"), Notification = model("NotificationModel")

// --- Wi-Fi and Bluetooth model strings, with and without a translator ---
assert.equal(Network.detail({ connected: true }, t), "Đã kết nối")
assert.equal(Network.detail({ connected: true }), "Connected")
assert.equal(Network.detail({ known: false, security: "password" }), "Secured")
assert.equal(Network.detail({ known: false, security: "password" }, t), "Có mật khẩu")
assert.equal(Network.strengthLabel(1), "Strong signal")
assert.equal(Network.strengthLabel(1, t), "Tín hiệu mạnh")
assert.equal(Network.passwordProblem("short"), "Wi-Fi passwords have at least 8 characters.")
assert.equal(Network.passwordProblem("short", t), "Mật khẩu Wi-Fi có ít nhất 8 ký tự.")
assert.equal(Network.failure("saved", "Home", t), "Mật khẩu đã lưu không còn đúng. Hãy nhập mật khẩu mới.")
assert.equal(Network.failure("missing", "Home", t), "Không tìm thấy “Home”. Có thể nó ngoài tầm hoặc đang tắt.")
assert.equal(Network.failure("missing", "Home"), "“Home” was not found. It may be out of range or switched off.")

assert.equal(Bluetooth.detail({ busy: true, connected: false }), "Connecting…")
assert.equal(Bluetooth.detail({ busy: true, connected: false }, t), "Đang kết nối…")
assert.equal(Bluetooth.detail({ connected: true, battery: 0.5 }, t), "Đã kết nối, 50%")
assert.equal(Bluetooth.question({ kind: "confirm" }, "Mouse", t), "“Mouse” có hiển thị mã này không?")
assert.equal(Bluetooth.question({ kind: "confirm" }, "Mouse"), "Does “Mouse” show this code?")
assert.equal(Bluetooth.answerProblem({ kind: "passkey" }, "x", t), "Mã là số tối đa 6 chữ số.")
assert.equal(Bluetooth.answerProblem({ kind: "passkey" }, "x"), "The code is a number of up to 6 digits.")
assert.equal(Bluetooth.failure("pair", "Mouse", t), "Không thể ghép nối “Mouse”. Hãy chắc chắn nó vẫn ở chế độ ghép nối rồi thử lại.")

// --- permission dialog, search groups and shortcut editor ---
assert.equal(Permission.hint({ failed: true }, false, t).text, "Chưa đúng. Hãy thử lại.")
assert.equal(Permission.hint({ failed: true }, false).text, "That was not right. Try again.")
assert.equal(Permission.hint({}, true, t).text, "Đang kiểm tra…")
assert.equal(Permission.placeholder("Password:", "Ada", t), "Mật khẩu của Ada")
assert.equal(Permission.placeholder("Password:", "Ada"), "Password of Ada")

const calculator = Search.results("1+1", [], [], value => value, 8, t)
assert.equal(calculator[0].group, "Máy tính")
assert.equal(Search.results("1+1", [], [], value => value, 8)[0].group, "Calculator")
const app = { id: "app.x", name: "X", genericName: "", comment: "", keywords: [], icon: "" }
assert.equal(Search.results("x", [app], [], value => String(value).toLowerCase(), 8, t)[0].group, "Ứng dụng")
const action = { id: "a", title: "Action X", keywords: [], glyph: "" }
assert.equal(Search.results("x", [], [action], value => String(value).toLowerCase(), 8, t)[0].group, "Hành động")

assert.equal(ShortcutEditor.pressed(0x01000004, 0, 0, t).problem,
  "Enter cần Super, Ctrl hoặc Alt, nếu không sẽ không gõ được nữa.")
assert.equal(ShortcutEditor.pressed(0x01000004, 0, 0).problem,
  "Enter needs Super, Ctrl or Alt, or it could not be typed any more.")
assert.equal(ShortcutEditor.pressed(0x01ffffff, 0, 0, t).problem, "Không thể dùng phím này làm phím tắt.")
assert.equal(ShortcutEditor.note({
  fixed: "", place: true, default: ["Super+L"], shortcuts: ["Super+Q"],
  lost: [{ text: "Super+Q", to: "Lock screen" }]
}, t), 'Đã thay đổi. Mặc định: Super+L. Super+Q đang được "Lock screen" dùng.')
assert.equal(ShortcutEditor.note({
  fixed: "", place: true, default: ["Super+L"], shortcuts: ["Super+Q"], lost: []
}, t), "Đã thay đổi. Mặc định: Super+L.")
assert.deepEqual(ShortcutEditor.resetRows({
  actions: [
    { place: true, title: "Terminal", shortcuts: [], default: ["Super+Return"] },
    { place: false, title: "Unchanged", shortcuts: [], default: [] }
  ]
}, t), [{ title: "Terminal", from: "không có", to: "Super+Return" }])
assert.equal(ShortcutEditor.errorText("", t), "Không thể thay đổi phím tắt.")
assert.equal(ShortcutEditor.errorText("", null), "The shortcut could not be changed.")

// --- Help diagnostics and notification fallback group ---
const change = name => ({ at: "2026-12-27T09:00:00+0700", what: "upgraded", name, versions: "1 -> 2" })
const report = {
  system: { tom: "0.3", kernel: "7.4", hardware: { model: "M1" } },
  hardware: { hints: [] }, updates: null, connection: null,
  log: { available: true, changes: [change("b"), change("a")] }
}
const viSummary = Help.summary(report, t)
assert.equal(viSummary[0].detail, "Tom 0.3, nhân 7.4, M1")
assert.equal(viSummary[viSummary.length - 1].detail, "2 vào 2026-12-27: b, a")
const enSummary = Help.summary(report)
assert.equal(enSummary[0].detail, "Tom 0.3, kernel 7.4, M1")
assert.equal(enSummary[enSummary.length - 1].detail, "2 on 2026-12-27: b, a")

assert.equal(Notification.groups([{ app: "", n: 1 }], t)[0].app, "Khác")
assert.equal(Notification.groups([{ app: "", n: 1 }])[0].app, "Other")
assert.equal(Notification.groups([{ app: "Mail", n: 1 }], t)[0].app, "Mail")
EOL
  pass "Network, Bluetooth, Permission, Search, ShortcutEditor, Help and Notification models localize with English fallback"
else
  skip "translated shell model checks" "node not found"
fi

pass "s0-shell-i18n-audit"
