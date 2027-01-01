"""The welcome against stubs, with the real `tom` and real files; see harness.py.

Usage: welcome.py <repository> <temporary directory> [<screenshot directory>]
Runs with TOM_TEST_WELCOME, on a home where nobody has logged in yet. What
checkupdates answers is in <temporary directory>/answers; timedatectl and
pkexec are stand-ins in PATH.
"""

import json
import time

from PySide6.QtCore import Qt
from PySide6.QtTest import QTest

import harness
from harness import HOME, TMP, check, finish, js, names, panels, quickshell, search, shoot, wait

RECORD = HOME / ".local/state/tom/welcome.json"
CONFIG = HOME / ".config/tom"
STEPS = ["hello", "region", "network", "keyboard", "updates", "appearance", "tour", "finish"]


def window():
    return next((w for w in panels() if w.title() in ("Welcome to Tom", "Chào mừng đến với Tom")), None)


def shows(text):
    return harness.search(window(), f"typeof item.text === 'string' && item.text.indexOf({json.dumps(text)}) >= 0", "true") is True


def click(name):
    condition = f"item.objectName === {json.dumps(name)}"
    harness.search(window(), condition, "(function() { for (var up = item; up; up = up.parent) if (up.reveal) up.reveal(item) })()")
    QTest.qWait(50)
    return harness.click(window(), condition)


def press(code):
    window().requestActivate()
    wait(lambda: window().isActive())
    QTest.keyClick(window(), code)
    QTest.qWait(50)


def recorded():
    """The record once it has been written, or None."""
    try:
        return json.loads(RECORD.read_text())
    except (OSError, ValueError):
        return None


def at(state, step):
    return wait(lambda: (recorded() or {}).get("state") == state and recorded().get("step") == step)


def saved(name, line):
    return wait(lambda: (CONFIG / name).exists() and line in (CONFIG / name).read_text())


# --- the first login ------------------------------------------------------------
check(wait(lambda: window() is not None), "at the first login the welcome opens")
check(at("started", "hello"), "and is recorded as started")
check(js("welcome.steps.map(s => s.id)") == STEPS, "it shows the full eight-step flow")
check(shows("No account is needed"), "it begins without asking for anything")
shoot("welcome-hello")

press(Qt.Key.Key_Return)
check(wait(lambda: js("welcome.step") == "region"), "Enter goes to the region step")
check(wait(lambda: js("settings.reading !== null")), "the settings are read for the region and keyboard choices")
check(js("settings.active") is False, "without opening Settings")

# --- region: language, locale and time zone live --------------------------------
check(shows("Language and region") and shows("Region"), "the region step shows language and locale")
choose = lambda name, query, value: harness.pick(window(), name, query, value)
check(choose("language.locale", "viet", "vi") and wait(lambda: js("i18n.locale") == "vi"), "choosing Tiếng Việt from the list switches the shell at once")
check(saved("language.conf", "language = vi"), "the language is in language.conf")
wait(lambda: not js("settings.busy"))
check(wait(lambda: shows("Ngôn ngữ và khu vực")), "the region page follows the new language")
check(js("settings.data.settings.find(s => s.key === 'language.format').value") == "en_US.UTF-8", "the region stays independent of the display language")
wait(lambda: not js("settings.busy"))
check(wait(lambda: shows("Ứng dụng và hệ thống")), "the system is offered the same")
harness.click(window(), "item.objectName === 'language.format'")
check(wait(lambda: harness.search(window(), "item.objectName === 'option-list'", "item.found.length") > 100), "the region list has more than a hundred")
check(harness.search(window(), "item.objectName === 'option-list'", "item.found[0].value + ' ' + item.found[0].heading") == "vi_VN.UTF-8 Tiếng Việt",
      "with those of the language first, under its name")
QTest.qWait(200)
shoot("welcome-region-list")
press(Qt.Key.Key_Escape)
check(wait(lambda: harness.search(window(), "item.objectName === 'option-list'", "true") is None) and js("welcome.active") is True,
      "Escape closes only the list")
check(harness.search(window(), "item.objectName === 'language.format'", "item.activeFocus"), "and the button has the keyboard again")
check(choose("language.locale", "deutsch", "de") and saved("language.conf", "language = de"), "another language can be chosen")
wait(lambda: not js("settings.busy"))
check(js("i18n.locale") == "de" and "locale = de_DE.UTF-8" not in (CONFIG / "language.conf").read_text(), "the display language resolves generically and the region stays independent")
wait(lambda: not js("settings.busy"))
check(choose("language.format", "austria", "de_AT.UTF-8") and saved("language.conf", "locale = de_AT.UTF-8"), "the region can be another")
wait(lambda: not js("settings.busy"))
check(choose("language.locale", "english", "en") and saved("language.conf", "language = en"), "and back to English")
wait(lambda: not js("settings.busy"))
check("language = en" in (CONFIG / "language.conf").read_text() and "locale = de_AT.UTF-8" in (CONFIG / "language.conf").read_text(), "a region that was chosen stays")
(TMP / "answers/timezone-fail").write_text("1")
check(click("system-language-apply") and wait(lambda: shows("The system was not changed")), "a refused change of the system is said")
(TMP / "answers/timezone-fail").unlink()
check(choose("language.format", "united states", "en_US.UTF-8") and saved("language.conf", "locale = en_US.UTF-8"), "the region can be changed back")
wait(lambda: not js("settings.busy"))
check(wait(lambda: js("region.zone") == "UTC"), "the current time zone is read with timedatectl")
check(choose("timezone", "ho chi", "Asia/Ho_Chi_Minh") and wait(lambda: (TMP / "answers/timezone").read_text().strip() == "Asia/Ho_Chi_Minh"),
      "a time zone is found with a space typed, and applied")
check(wait(lambda: shows("Time zone set to Asia/Ho_Chi_Minh")), "the step says the time zone changed")
check("bin/tom-region-timezone Asia/Ho_Chi_Minh" in (TMP.parent / "pkexec-calls").read_text(),
      "without root it asks pkexec for the helper")
check("set-timezone Asia/Ho_Chi_Minh" in (TMP.parent / "timezone-calls").read_text(), "the helper runs timedatectl")
(TMP / "answers/timezone-fail").write_text("1")
check(choose("timezone", "paris", "Europe/Paris") and wait(lambda: shows("The time zone was not changed:")),
      "a refused or unavailable time zone leaves a clear state")
check(shows("which was not given") and not shows("Error executing command"), "without the words of the program that asked")
check((TMP / "answers/timezone").read_text().strip() == "Asia/Ho_Chi_Minh"
      and wait(lambda: harness.search(window(), "item.objectName === 'timezone'", "item.label") == "Ho Chi Minh"), "and the previous zone stays")
(TMP / "answers/timezone-fail").unlink()
check(choose("timezone", "paris", "Europe/Paris") and wait(lambda: (TMP / "answers/timezone").read_text().strip() == "Europe/Paris"),
      "trying again works once the helper is allowed")
check(wait(lambda: shows("Time zone set to Europe/Paris")), "the new zone is confirmed")
shoot("welcome-region")

# --- small displays: the window stays between the bars --------------------------
for height, bars in ((800, 104), (768, 104), (1600, 104)):
    harness.quickshell.plug({"name": "one", "width": 1280, "height": height})
    QTest.qWait(50)
    room = height - bars
    check(window().height() <= min(670, room), f"the welcome fits a display {height} high: {window().height()} of {room}")
harness.quickshell.plug({"name": "one"})
QTest.qWait(50)

# --- network --------------------------------------------------------------------
check(click("welcome-next") and wait(lambda: js("welcome.step") == "network"), "the button goes on to the network")
check(wait(lambda: shows("Neighbour")), "networks nearby are listed")
check(at("started", "network"), "each step is recorded")
shoot("welcome-network")
check(js("network.scanning") is True, "they are looked for while this is shown")

# --- keyboard: layout, variant and Super ----------------------------------------
check(click("welcome-next") and wait(lambda: js("welcome.step") == "keyboard"), "then to the keyboard")
check(js("network.scanning") is False, "the network scan stops afterwards")
check(choose("keyboard.layout", "german", "de") and saved("keyboard.conf", "layout = de"), "the layout is saved")
wait(lambda: not js("settings.busy"))
check(choose("keyboard.variant", "dead", "nodeadkeys"), "the variants are those of the layout")
check(saved("keyboard.conf", "variant = nodeadkeys"), "the variant is saved")
wait(lambda: not js("settings.busy"))
window().requestActivate()
check(click("try-typing"), "there is a field to try the keys in")
for letter in "nap":
    QTest.keyClick(window(), letter)
check(harness.search(window(), "item.objectName === 'try-typing'", "item.text") == "nap", "which takes text")
check(harness.click(window(), "item.objectName === 'keyboard.super-position'"), "the Super position popup opens")
check(wait(lambda: harness.search(window(), "item.objectName === 'option-list'", "true")), "with its choices")
check(harness.click(window(), "item.objectName === 'keyboard.super-position=win'") and saved("keyboard.conf", "super-position = win"), "the Super position is saved")
check(wait(lambda: harness.search(window(), "String(item.Accessible.name).indexOf('Super, Alt') >= 0", "true")), "and the picture follows")
wait(lambda: not js("settings.busy"))
shoot("welcome-keyboard")

# --- updates --------------------------------------------------------------------
check(click("welcome-next") and wait(lambda: js("welcome.step") == "updates"), "the button goes on to updates")
check(wait(lambda: shows("Not checked yet")) and not (TMP / "calls").exists(), "nothing asks for updates by itself")
(TMP / "answers/checkupdates").write_text("linux 7.4-1 -> 7.5-1\n")
check(click("Check now Not checked yet") and wait(lambda: shows("1 update available")), "a check finds one")
check(shows("tom update apply") and shows("cannot install updates from a window yet"), "and the page says how to install it")
shoot("welcome-updates")

# --- appearance -----------------------------------------------------------------
click("welcome-next")
check(wait(lambda: js("welcome.step") == "appearance"), "then to the look")
check(wait(lambda: js("settings.reading !== null")), "the look settings are read")
check(js("settings.active") is False, "without opening Settings")
QTest.qWait(100)
shoot("welcome-appearance")
check(shows("Light or dark") and shows("Accent color"), "it offers light or dark and the accent color")
check(search(window(), "item.objectName === 'style-classic' || item.objectName === 'style-sleek'", "true") is None,
      "without a style picker")
check(harness.click(window(), "item.objectName === 'appearance.mode'"), "the light/dark popup opens")
check(wait(lambda: harness.search(window(), "item.objectName === 'option-list'", "true")), "with its choices")
check(harness.click(window(), "item.objectName === 'appearance.mode=dark'") and wait(lambda: js("theme.mode") == "dark"), "dark mode recolors the desktop")
wait(lambda: not js("settings.busy"))
js("settings.set('appearance.accent', '#4a7fc1')")
check(wait(lambda: js("theme.colors.accent") == "#4a7fc1"), "and so does an accent color")
wait(lambda: not js("settings.busy"))
check(not (CONFIG / "style").exists(), "without choosing a style")
check(window() is not None and js("welcome.step") == "appearance", "and the welcome stays")
shoot("welcome-appearance")

# --- the tour -------------------------------------------------------------------
click("welcome-next")
check(wait(lambda: js("welcome.step") == "tour"), "then the tour")
check(wait(lambda: js("shortcuts.groups.length") > 0) and wait(lambda: shows("Space")), "the tour shows the keys in use")
check(js("welcome.wasTried('search')") is False, "nothing is done yet")
js("surfaces.toggle('search')")
QTest.qWait(50)
harness.key(Qt.Key.Key_Escape)
check(js("welcome.wasTried('search')") is True, "using the shortcut ticks it off")
check(click("show-action-center") and js("surfaces.current") == "action-center", "Show me opens it instead")
js("surfaces.close()")
check(js("welcome.wasTried('action-center') && !welcome.wasTried('menu')") is True, "only what was opened counts")
shoot("welcome-tour")

# --- leaving and coming back ----------------------------------------------------
check(at("started", "tour"), "an interruption would go on here")
window().close()
check(wait(lambda: window() is None) and at("closed", "tour"), "closing the window is respected")
check(wait(lambda: js("actions.tree[0].title") == "Get Started"), "the menu then offers to go on")
check(js("actions.run('welcome.start')") is True and wait(lambda: window() is not None), "which opens it again")
check(js("welcome.step") == "tour", "where it was left")
check(shows("Do not offer again"), "it can be dismissed for good")
click("welcome-back")
check(js("welcome.step") == "appearance", "Back goes back")
QTest.qWait(200)
check(recorded()["state"] == "closed", "opened again, it will not come at the next login")
js("welcome.show('finish')")
QTest.qWait(50)
shoot("welcome-finish")
check(shows("Keyboard shortcuts") and click("welcome-next"), "the last step ends it")
check(wait(lambda: window() is None) and wait(lambda: recorded()["state"] == "done"), "for good")
check(wait(lambda: js("actions.tree[0].id") == "apps"), "and the menu no longer offers it")
before = RECORD.read_text()
check(js("actions.run('welcome')") is True and js("welcome.step") == "hello", "Help still has it, from the start")
js("welcome.next()")
js("welcome.close()")
time.sleep(0.3)
QTest.qWait(300)
check(RECORD.read_text() == before, "and looking again changes nothing")
check("Settings" not in [w.title() for w in panels()] and quickshell.commands == [], "no program was started on the way")
finish()
