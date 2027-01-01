"""Settings > Displays: sizes to choose from, a question after another resolution,
and what the page says when a display cannot follow. s0-displays.sh has the
stand-in for hyprctl, with its state in <temporary directory>/state.json."""

import json
import os
from pathlib import Path

from PySide6.QtCore import Qt
from PySide6.QtTest import QTest

import harness
from harness import HOME, check, finish, js, panels, pick, shoot, wait

STATE = Path(os.environ["TOM_TEST_DISPLAYS"])
CONF = HOME / ".config/tom/displays.conf"


def window():
    return next(w for w in panels() if w.title() == "Settings")


def search(condition, result):
    return harness.search(window(), condition, result)


def shows(text):
    return search(f"typeof item.text === 'string' && item.text.indexOf({json.dumps(text)}) >= 0", "true") is True


def click(name):
    return harness.click(window(), f"item.objectName === '{name}'")


def now():
    state = json.loads(STATE.read_text())[0]
    return f"{state['width']}x{state['height']}@{int(state['refreshRate'])} {state['scale']}"


def settled():
    QTest.qWait(100)
    return wait(lambda: not js("displays.busy"), 10) and wait(lambda: js("displays.list.length") == 1, 10)


def quiet():
    # Long enough for a file watcher and the reading it asks for.
    QTest.qWait(450)
    return js("settings.notice") == "" and js("settings.canApply") is False


js("settings.open('displays')")
check(wait(lambda: js("displays.list.length") == 1, 10), "the page reads the displays")
QTest.qWait(300)
SIZE, RATE = "display-size-DP-1", "display-rate-DP-1"
check(shows("Fine Displays 27") and shows("Looks like 2048 × 1152, with 2560 × 1440 pixels."), "it names the display and what it has")
check(search(f"item.objectName === '{SIZE}'", "item.label") == "Automatic", "nothing is chosen at first")
check(not shows("125%") and not shows("Scale"), "there are no percentages")
click(SIZE)
wait(lambda: search("item.objectName === 'option-list'", "true"))
QTest.qWait(200)
options = json.loads(search("item.objectName === 'option-list'", "JSON.stringify(item.options)"))
check([o["label"] for o in options] == ["Automatic", "2560 × 1440", "2048 × 1152", "1920 × 1080", "1600 × 900", "1280 × 720", "1920 × 1080"],
      "the list has the sizes")
check(options[0]["detail"] == "2048 × 1152" and options[1]["detail"] == "Most space" and options[-1]["heading"] == "Other resolutions",
      "and says which is what")
shoot("displays-sizes")
QTest.keyClick(window(), Qt.Key.Key_Escape)

check(pick(window(), SIZE, "1600", "preferred 1.6") and settled() and now() == "2560x1440@144 1.6", "a larger size of things is applied")
check(js("displays.question") is None, "without a question, because the picture stays")
check(CONF.read_text() == "output.DP-1 = preferred, 1.6\n", "it is in displays.conf")
check(wait(lambda: search(f"item.objectName === '{SIZE}'", "item.label") == "1600 × 900"), "and shown")
check(quiet(), "and the change the user just made is not announced as changed on disk")

check(pick(window(), SIZE, "60.00", "1920x1080@60.00 1") and settled() and now() == "1920x1080@60 1", "another resolution is applied")
check(wait(lambda: js("displays.question !== null")) and shows("Keep this resolution?"), "and has to be confirmed")
QTest.qWait(150)
shoot("displays-question")
click("display-question-cancel")
check(settled() and wait(lambda: now() == "2560x1440@144 1.6"), "Go back returns to the one from before")
check(js("displays.question") is None, "without another question")

settled()
check(pick(window(), SIZE, "60.00", "1920x1080@60.00 1") and settled() and wait(lambda: js("displays.question !== null")),
      "the other resolution asks again")
js("displays.question = { name: displays.question.name, value: displays.question.value, left: 2 }")
check(wait(lambda: js("displays.question") is None, 5) and settled() and wait(lambda: now() == "2560x1440@144 1.6"),
      "without an answer it goes back by itself")

settled()
check(pick(window(), SIZE, "60.00", "1920x1080@60.00 1") and settled() and wait(lambda: js("displays.question !== null")),
      "the other resolution asks again")
click("display-question-accept")
QTest.qWait(200)
check(js("displays.question") is None and now() == "1920x1080@60 1", "Keep keeps it")
check(quiet(), "kept without a changed-on-disk notice or Apply")
check(pick(window(), RATE, "50", "1920x1080@50.00") and settled() and now() == "1920x1080@50 1", "the refresh rate can be chosen")
wait(lambda: js("displays.question !== null"))
click("display-question-accept")

settled()
(STATE.parent / "stuck").write_text("")
pick(window(), SIZE, "1280", "preferred 2")
wait(lambda: not js("displays.busy"), 15)
check(wait(lambda: shows("did not take that size")), "a display that does not follow is said")
check(js("displays.question") is None and "1920x1080@50.00, 1" in CONF.read_text(), "and nothing has changed")
(STATE.parent / "stuck").unlink()
check(pick(window(), SIZE, "auto", "auto") and settled() and now() == "2560x1440@144 1.25", "Automatic is the way back")
wait(lambda: js("displays.question !== null"))
click("display-question-accept")
QTest.qWait(200)
check(not shows("did not take that size"), "and the message is gone")
check(quiet(), "still without a changed-on-disk notice")
shoot("displays")
CONF.write_text(CONF.read_text() + "# written outside Settings\n")
check(wait(lambda: "displays.conf changed on disk" in js("settings.notice"), 5), "a change from elsewhere is still announced")
check(js("settings.canApply") is True, "and offers Apply")
finish()
