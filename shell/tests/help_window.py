"""Help and its diagnostics against stubs, with the real topics and the real
`tom-help-diagnostics` on a made-up computer; see harness.py.

Usage: help_window.py <repository> <temporary directory> [<screenshot directory>]
"""

import json

from PySide6.QtCore import Qt
from PySide6.QtTest import QTest

import harness
from harness import HOME, REPO, check, finish, js, names, panels, quickshell, shoot, wait

TOPICS = json.loads((REPO / "shell/help/topics.json").read_text())["topics"]


def window():
    return next((w for w in panels() if w.title() == "Help"), None)


def shows(text):
    return harness.search(window(), f"typeof item.text === 'string' && item.text.indexOf({json.dumps(text)}) >= 0", "true") is True


def seen(text):
    return wait(lambda: shows(text))


def click_condition(condition):
    window().requestActivate()
    wait(lambda: window().isActive(), 2)

    def ready():
        harness.search(window(), condition, "(function() { for (var up = item; up; up = up.parent) if (up.reveal) up.reveal(item) })()")
        place = harness.search(window(), condition, "item.mapToItem(null, item.width / 2, item.height / 2)")
        return place is not None and 0 <= place.x() < window().width() and 0 <= place.y() < window().height()

    if not wait(ready, 3):
        return False
    return harness.click(window(), condition)


def click(name):
    return click_condition(f"item.objectName === {json.dumps(name)}")


def press(code, text=""):
    window().requestActivate()
    wait(lambda: window().isActive())
    for letter in text:
        QTest.keyClick(window(), letter)
    if code:
        QTest.keyClick(window(), code)
    QTest.qWait(50)


# --- topics -----------------------------------------------------------------------
check(window() is None and js("help.active") is False, "after the welcome is done nothing opens by itself")
check(js("actions.run('help')") is True and wait(lambda: window() is not None), "Help opens from the menu")
check(js("help.topic") == TOPICS[0]["id"] and seen("Super+Space"), "at the first topic, with the keys in use")
shoot("help")
for topic in TOPICS:
    js(f"help.open('{topic['id']}')")
    check(seen(topic["summary"]) and shows(topic["sections"][0]["title"]), f"{topic['id']} is shown")
    shoot(f"help-{topic['id']}")
check(js("help.open('nonsense')") == "" and js("help.topic") == TOPICS[-1]["id"], "an unknown topic changes nothing")

# --- search -----------------------------------------------------------------------
check(click("help-search"), "there is a search field")
press(None, "forgot no sound")
check(shows("Nothing found"), "a search without results says so")
press(Qt.Key.Key_Escape)
press(None, "uninstall")
check(shows("Remove an app"), "other words for the same thing are found")
shoot("help-search")
press(Qt.Key.Key_Return)
check(js("help.topic") == "apps" and js("help.section") == "remove", "Enter goes to the section")
press(Qt.Key.Key_Escape)
press(None, "minimize")
check(shows("Super+M"), "single shortcuts are found, too")
press(Qt.Key.Key_Escape)
press(Qt.Key.Key_Down)
check(js("help.topic") == TOPICS[[t["id"] for t in TOPICS].index("apps") + 1]["id"], "without a search the arrows turn the pages")

# --- keys the user has changed ----------------------------------------------------
keys = HOME / ".config/tom/keybindings"
keys.mkdir(parents=True, exist_ok=True)
(keys / "mine.conf").write_text("shell.search = Super+J\nshell.menu = none\n")
js("help.open('start')")
check(seen("Super+J") and shows("(no shortcut set)"), "Help names the changed keys")

# --- where it leads ----------------------------------------------------------------
js("help.open('appearance')")
check(seen("Tom's default look") and not shows("Classic and Sleek") and not shows("Choose a style"),
      "the look is described without a style picker")
check(seen("Choose colors") and click("Choose colors"), "a topic leads to its setting")
check(js("settings.active && settings.key") == "appearance.mode", "which Settings shows")
js("settings.open('about')")
check(js("settings.close()") is None, "and can be closed")
js("help.open('devices')")
check(wait(lambda: shows("Open the Wi-Fi list")) and click("Open the Wi-Fi list") and js("surfaces.page") == "wifi", "or to a picker")
js("surfaces.close()")
js("help.open('apps.terminal')")
COPY = "item.Accessible.name === 'Copy, pacman -Ss drawing'"
check(wait(lambda: 0 < (harness.search(window(), COPY, "item.mapToItem(null, 0, item.height).y") or 0) < window().height()), "the page scrolls to the section")
check(click_condition(COPY) and quickshell.clipboard == "pacman -Ss drawing", "commands can be copied, and are not run")

js("help.close()")
js("surfaces.toggle('shortcuts')")
QTest.qWait(50)
sheet = next(w for w in panels() if harness.name(w) == "tom-shortcuts")
check(harness.click(sheet, "item.objectName === 'open-help'"), "the cheat sheet of Super+/ links here")
check(js("help.topic") == "shortcuts" and js("surfaces.current") == "" and window() is not None, "and makes way")

# --- the user manual ------------------------------------------------------------------
def scrolled():
    return harness.search(window(), "item.objectName === 'manual-page'", "item.contentY")


def reading():
    return harness.search(window(), "item.objectName === 'manual-focus'", "true") is True


js("help.close()")
check(js("actions.run('manual')") is True and wait(lambda: window() is not None), "the user manual opens from the menu")
check(js("help.topic") == "manual" and seen("What Tom is") and shows("Command reference"), "at its contents")
check(harness.search(window(), "item.objectName === 'manual-page'", "(item.forceActiveFocus(), true)") is True and reading(),
      "its text has the keyboard, and shows it")
shoot("help-manual")
press(Qt.Key.Key_PageDown)
check(wait(lambda: scrolled() > 40), "Page Down scrolls")
press(Qt.Key.Key_Home)
check(scrolled() == 0, "and Home goes back up")
check(click("manual-chapter-command-reference") and seen("tom version | help"), "a chapter opens")
check(shows("tom settings list") and not shows("`"), "with its commands, and no Markdown")
shoot("help-manual-chapter")
check(reading(), "its text keeps the keyboard")
check(click("manual-next") is True and js("help.section") == "command-reference", "after the last chapter there is no next one")
check(click("manual-previous") and seen("Known limitations and real blockers"), "Previous goes back one")
check(scrolled() == 0, "to the top of it")
check(click("manual-contents") and seen("What Tom is") and js("help.section") == "", "Contents leads back")
js("help.show('manual', 'themes-and-cursor')")
check(seen("Themes and cursor") and js("help.section") == "themes-and-cursor", "a link to a section opens its chapter")
link = "typeof item.source === 'string' && item.source.indexOf('](#known-limitations-and-real-blockers)') >= 0"
js("help.show('manual', '')")
check(seen("minimal, modular Linux desktop") and harness.search(window(), link, "(item.linkActivated('#known-limitations-and-real-blockers'), true)") is True
      and js("help.section") == "known-limitations-and-real-blockers", "links inside the manual work")
check(harness.search(window(), "typeof item.source === 'string'", "(item.linkActivated('https://example.org'), true)") is True
      and js("help.section") == "known-limitations-and-real-blockers", "others lead nowhere")
check(harness.search(window(), "item.objectName === 'manual-page'", "(item.forceActiveFocus(), true)") is True, "the text can take the keyboard")
press(Qt.Key.Key_Escape)
check(wait(lambda: window() is None), "Escape closes it")
check(js("help.manual") is None, "and the file is let go")

js("help.open('start')")
wait(lambda: window() is not None)
check(click("open-manual") and js("help.topic") == "manual" and seen("What Tom is"), "the sidebar has it, too")
lost = harness.TMP / "lost.md"
js(f"help.manualPath = {json.dumps(str(lost))}")
check(seen("The manual could not be read from") and shows("Reinstalling Tom"), "a missing manual is said to be missing")
check(harness.search(window(), "item.objectName === 'manual-state' && item.kind === 'error'", "true") is True, "as an error like all others")
shoot("help-manual-missing")
check(click("manual-retry") and shows("The manual could not be read from"), "Try again says so again")
lost.write_text("# M\n\n## Only chapter\n\nHello **there**.\n")
click("manual-retry")
check(seen("Only chapter"), "and it is shown once it is back")
js("help.open('start')")
check(seen(TOPICS[0]["summary"]), "and the topics always work")
check(quickshell.commands == [], "no program was started for the manual")

# --- diagnostics ---------------------------------------------------------------------
check(click("get-help"), "Get Help is always in reach")
check(seen("Nap Book 9") and shows("without a bound driver"), "the report describes the computer and names problems")
check(shows("Not connected.") and shows("Not checked yet."), "it works offline")
check(shows("2 on 2026-12-27: linux, mesa"), "recent package changes are summed up")
shoot("help-diagnostics")
check(click("show-report") and seen("## Recent package changes"), "all of the text can be read first")
check(click("copy-diagnostics") and quickshell.clipboard == js("help.report.text"), "Copy takes exactly that text")
check(seen("Copied"), "and says so")
check("Processor: Cat Core 3000" in quickshell.clipboard and "upgraded linux (7.4-1 -> 7.5-1)" in quickshell.clipboard, "with the facts")
check(not any(secret in quickshell.clipboard for secret in ("SERIAL", "ada-secret", "a0b1c2d3e4f5", "00:11:22:33:44:55", "/home")), "and nothing personal")
shoot("help-report")
check(click("gather-again") and wait(lambda: not js("help.gathering")) and js("help.copied") is False, "it can be read again")
check(quickshell.commands == [], "no program was started")
js("help.close()")
check(wait(lambda: window() is None), "Help closes")
finish()
