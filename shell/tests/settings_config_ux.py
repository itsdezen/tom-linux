"""Config paths, dotfiles links and outside edits in Settings against stubs;
see harness.py.

The fixture starts with symlinked keyboard.conf and shell.json in a dotfiles
folder outside ~/.config. The run checks that the page shows the config path
and the real path, copies either path and opens the real file through the
stubbed xdg-open call (nothing is spawned), that an outside edit reloads with
the notice, that a first file appearing as a new symlink is followed and
watched at both ends, that saving writes through links without replacing them,
that a newer outside edit wins and is announced, and that the new labels
follow a live language switch.

Usage: settings_config_ux.py <repository> <temporary directory> [<screenshot directory>]
"""

import json
import os
import sys
from pathlib import Path

TMP = Path(sys.argv[2]).resolve()
# The engine and Quickshell see the HOME from the environment; use the same
# spelling so path strings match even when a temp directory has a symlink.
HOME = Path(os.environ["HOME"]) if os.environ.get("HOME") else TMP / "home"
CONFIG = HOME / ".config/tom"
DOTFILES = HOME / "dotfiles"


def setup_fixture():
    CONFIG.mkdir(parents=True, exist_ok=True)
    DOTFILES.mkdir(parents=True, exist_ok=True)
    (DOTFILES / "keyboard.conf").write_text("layout = us\n")
    (DOTFILES / "shell.json").write_text('{"mine": 1}\n')
    for name, target in (("keyboard.conf", "../../dotfiles/keyboard.conf"),
                         ("shell.json", str(DOTFILES / "shell.json"))):
        link = CONFIG / name
        if link.is_symlink() or link.exists():
            link.unlink()
        link.symlink_to(target)
    for stale in (CONFIG / "input.conf", DOTFILES / "input.conf"):
        if stale.is_symlink() or stale.exists():
            stale.unlink()


# The shell loads on importing harness, so the fixture must exist first.
setup_fixture()

from PySide6.QtTest import QTest  # noqa: E402

import harness  # noqa: E402
from harness import check, finish, js, panels, quickshell, shoot, tom, wait  # noqa: E402


def window():
    return next((w for w in panels() if w.title() in ("Settings", "Cài đặt")), None)


def search(condition, result):
    return harness.search(window(), condition, result)


def click(name):
    """Click a named control, revealing it on the page first."""
    condition = f"item.objectName === {json.dumps(name)}"
    # Twice, because the page can still grow while its settings are read.
    for _ in range(2):
        search(condition, "(function() { for (var up = item; up; up = up.parent) if (up.reveal) up.reveal(item) })()")
        QTest.qWait(50)
    return harness.click(window(), condition)


def shows(text):
    return search(f"typeof item.text === 'string' && item.text.indexOf({json.dumps(text)}) >= 0", "true") is True


def idle():
    QTest.qWait(150)
    return wait(lambda: not js("settings.busy") and js("settings.reading !== null"), 20)


def value(key):
    return js(f"settings.data.settings.find(s => s.key === '{key}').value")


def watched():
    raw = js("settings.watched")
    return [str(path) for path in raw] if raw else []


KEYBOARD_LINK = str(CONFIG / "keyboard.conf")
KEYBOARD_REAL = str(DOTFILES / "keyboard.conf")
INPUT_LINK = str(CONFIG / "input.conf")
INPUT_REAL = str(DOTFILES / "input.conf")

# --- the linked config file and its two paths ----------------------------------
js("settings.open('keyboard')")
check(wait(lambda: window() is not None), "Settings opens at the keyboard page")
check(idle(), "settings are read")
files = js("settings.data.files")
keyboard = next((file for file in files if file.get("name") == "keyboard.conf"), None)
check(keyboard is not None and keyboard["path"] == KEYBOARD_LINK and keyboard["exists"] is True,
      "the engine reports the config path and that it exists")
check(bool(keyboard and keyboard.get("linked_to"))
      and os.path.normpath(keyboard["linked_to"]) == os.path.normpath(KEYBOARD_REAL),
      "the engine resolves the dotfiles link target")
check((CONFIG / "keyboard.conf").is_symlink(), "the config path is a symlink")
check(shows("Real path: ~/dotfiles/keyboard.conf"), "the page shows the real path of a linked file")
check(shows("Copy real path"), "and offers a Copy real path action")
paths = {os.path.normpath(path) for path in watched()}
check(os.path.normpath(KEYBOARD_LINK) in paths and os.path.normpath(KEYBOARD_REAL) in paths,
      "the watcher follows both ends of the link")

check(click("file-copy-real-keyboard.conf"), "the linked file has its Copy real path button")
check(quickshell.clipboard == KEYBOARD_REAL, "Copy real path copies the link target")
check(click("file-copy-keyboard.conf") and quickshell.clipboard == KEYBOARD_LINK,
      "Copy path copies the config path")
check(click("file-open-keyboard.conf"), "the linked file has its Open config file button")
check(quickshell.commands and quickshell.commands[-1] == ["xdg-open", KEYBOARD_REAL],
      "Open config file targets the real file through the stubbed xdg-open")
check((CONFIG / "keyboard.conf").is_symlink() and os.readlink(CONFIG / "keyboard.conf") == "../../dotfiles/keyboard.conf",
      "copying and opening leave the symlink untouched")
shoot("settings-config-ux-linked")

# --- an outside edit of the link target reloads live ----------------------------
(DOTFILES / "keyboard.conf").write_text("# by hand\nlayout = de\n")
check(wait(lambda: value("keyboard.layout") == "de"), "an outside edit of the link target appears")
check("keyboard.conf changed on disk" in js("settings.notice"), "and the reload notice names the file")
check(js("settings.canApply") is True, "Apply is offered for a hand-edited config")
check(wait(lambda: shows("Real path: ~/dotfiles/keyboard.conf")), "the real path stays shown after reload")
shoot("settings-config-ux-reloaded")
js("settings.apply()")
check(idle() and js("settings.notice") == "" and js("settings.canApply") is False,
      "Apply regenerates and clears the notice")

# --- a change writes through the link and keeps it a link -----------------------
js("settings.set('keyboard.layout', 'us,vn')")
check(idle() and value("keyboard.layout") == "us,vn", "a change saves through the symlink")
target_text = (DOTFILES / "keyboard.conf").read_text()
check("layout = us,vn" in target_text and "# by hand" in target_text,
      "the link target receives the edit and keeps comments")
check((CONFIG / "keyboard.conf").is_symlink(), "the config path is still a symlink")
check(os.readlink(CONFIG / "keyboard.conf") == "../../dotfiles/keyboard.conf", "the link itself is untouched")
check(js("settings.notice") == "", "an own change is not reported as foreign")

# --- both sides change before the watcher fires: the file wins ------------------
js("settings.watched = []")
(DOTFILES / "keyboard.conf").write_text("layout = fr\n")
js("settings.set('keyboard.layout', 'de')")
check(idle() and value("keyboard.layout") == "fr", "a newer outside edit wins over an unsaved change")
check("not saved" in js("settings.notice"), "and the notice says the change was not saved")
check("layout = fr" in (DOTFILES / "keyboard.conf").read_text(), "the newer file stays")
check((CONFIG / "keyboard.conf").is_symlink(), "the conflict leaves the symlink intact")

# --- a first config file appearing as a new dotfiles link ------------------------
js("settings.open('mouse')")
check(wait(lambda: js("settings.page") == "mouse") and idle(), "the mouse page opens")
check(not (CONFIG / "input.conf").exists() and not (CONFIG / "input.conf").is_symlink(),
      "input.conf starts absent")
check(shows("~/.config/tom/input.conf") and shows("Created by the first change"),
      "the page names the file that does not exist yet")
(DOTFILES / "input.conf").write_text("left-handed = true\n")
(CONFIG / "input.conf").symlink_to("../../dotfiles/input.conf")
check(wait(lambda: value("mouse.left-handed") is True), "a symlink created outside appears without restarting")
check("input.conf changed on disk" in js("settings.notice"), "and its change is announced")
check(wait(lambda: shows("Real path: ~/dotfiles/input.conf")), "the newly linked file shows its real path")
paths = {os.path.normpath(path) for path in watched()}
check(os.path.normpath(INPUT_LINK) in paths and os.path.normpath(INPUT_REAL) in paths,
      "the watcher follows both ends of the new link")
js("settings.set('mouse.left-handed', false)")
check(idle() and value("mouse.left-handed") is False, "a change saves to the newly linked file")
check("left-handed = false" in (DOTFILES / "input.conf").read_text(), "the new target gets the edit")
check((CONFIG / "input.conf").is_symlink(), "the new link stays a link")

# --- the new labels follow the language live ------------------------------------
js("settings.open('keyboard')")
check(wait(lambda: js("settings.page") == "keyboard") and idle(), "back on the keyboard page")
tom("settings", "set", "language.locale", "vi")
check(wait(lambda: js("i18n.locale") == "vi" and window() is not None and window().title() == "Cài đặt"),
      "the shell switches to Vietnamese live")
check(wait(lambda: shows("Đường dẫn thật: ~/dotfiles/keyboard.conf")), "the real-path label is Vietnamese")
check(shows("Sao chép đường dẫn thật"), "the Copy real path button is Vietnamese")
shoot("settings-config-ux-vi")
tom("settings", "set", "language.locale", "en")
check(wait(lambda: js("i18n.locale") == "en" and window() is not None and window().title() == "Settings"),
      "the shell switches back to English live")
check(wait(lambda: shows("Real path: ~/dotfiles/keyboard.conf")), "the real-path label is English again")

window().close()
QTest.qWait(80)
check(js("settings.active") is False and window() is None, "closing the window closes Settings")
check(js("settings.watched.length") == 0, "and stops watching the files")
finish()
