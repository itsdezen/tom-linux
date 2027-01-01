"""Change shortcuts in the Settings window against stubs, with the real `tom`.

Usage: shortcut_editor.py <repository> <temporary directory> [<screenshot directory>]
"""

from PySide6.QtCore import Qt
from PySide6.QtTest import QTest

import harness
from harness import HOME, check, finish, js, panels, shoot, wait

DIR = HOME / ".config/tom/keybindings"
OWN = DIR / "settings.conf"
FRAGMENT = HOME / ".local/state/tom/current/keybindings/hyprland.lua"
SUPER, SHIFT = Qt.KeyboardModifier.MetaModifier, Qt.KeyboardModifier.ShiftModifier


def window():
    return next(w for w in panels() if w.title() == "Settings")


def press(code, modifiers=Qt.KeyboardModifier.NoModifier):
    window().requestActivate()
    wait(lambda: window().isActive())
    QTest.keyClick(window(), code, modifiers)
    QTest.qWait(40)


def click(name):
    return harness.click(window(), f"item.objectName === '{name}'")


def focused():
    return js("activeFocusItem ? activeFocusItem.objectName : ''", window())


def focus(name):
    """Give a control the focus without using it."""
    return harness.search(window(), f"item.objectName === '{name}'", "(item.forceActiveFocus(), true)")


def exists(name):
    return harness.search(window(), f"item.objectName === '{name}'", "true") is True


def idle():
    QTest.qWait(150)
    return wait(lambda: not js("shortcutEditor.busy || settings.busy") and js("shortcutEditor.data !== null"), 20)


def keys(action):
    return js(f"shortcutEditor.data.actions.find(a => a.id === '{action}').shortcuts")


def only(query):
    """Filter the list, so that the rows are on the screen."""
    focus("shortcut-search")
    press(Qt.Key.Key_Escape)
    for letter in query:
        QTest.keyClick(window(), letter)
    QTest.qWait(80)


# --- the page -------------------------------------------------------------------
check(js("settings.open('shortcuts')") == "shortcuts" and idle(), "the page opens and reads the shortcuts")
QTest.qWait(200)
shoot("shortcuts")
check(exists("app.find=Super+F") and exists("add app.find"), "actions show their shortcuts")
check(not exists("add tab.next") and not exists("reset app.find"), "what belongs to apps cannot be changed, and defaults not reset")
only("super+d")
check(exists("desktop.show=Super+D") and not exists("app.find=Super+F"), "the list can be searched by keys")

# --- recording --------------------------------------------------------------------
only("find")
click("app.find=Super+F")
check(js("shortcutEditor.recording.old") == "Super+F" and focused() == "shortcut-listener", "a shortcut records a new one")
press(Qt.Key.Key_F)
check("needs Super" in js("shortcutEditor.problem") and js("shortcutEditor.recording !== null"), "a plain letter is refused")
press(Qt.Key.Key_Tab)
check(focused() == "shortcut-listener", "Tab does not leave the recording")
QTest.keyPress(window(), Qt.Key.Key_Meta, SUPER)
check(js("shortcutEditor.held") == ["Super"], "held keys are shown")
shoot("shortcuts-recording")
QTest.keyRelease(window(), Qt.Key.Key_Meta)
press(Qt.Key.Key_Escape)
check(js("shortcutEditor.recording") is None and not OWN.exists(), "Escape changes nothing")
check(wait(lambda: focused() == "app.find=Super+F"), "and the focus returns to the action")

press(Qt.Key.Key_Return)
press(Qt.Key.Key_F9, SUPER)
check(idle() and keys("app.find") == ["Super+F9"], "a free shortcut is used at once")
check(OWN.read_text().endswith("app.find = Super+F9\n"), "it is in the user's file")
check('tom.bind("SUPER + F9", "app.find"' in FRAGMENT.read_text(), "and in the generated bindings")
check(js("settings.notice + settings.error") == "", "an own change is not reported as foreign")
check(wait(lambda: focused() == "app.find=Super+F9"), "the new shortcut has the focus")

# --- a shortcut that is in use ------------------------------------------------------
click("add app.find")
press(Qt.Key.Key_D, SUPER)
check(js("shortcutEditor.conflict.owner") == "Show the desktop, or go back", "the other action is named")
shoot("shortcuts-conflict")
check(wait(lambda: focused() == "shortcut-accept"), "the answer has the focus")
press(Qt.Key.Key_Escape)
check(idle() and keys("desktop.show") == ["Super+D"], "Escape leaves it there")
click("add app.find")
press(Qt.Key.Key_D, SUPER)
click("shortcut-other")
check(js("shortcutEditor.recording !== null && shortcutEditor.conflict === null"), "other keys can be tried")
press(Qt.Key.Key_D, SUPER)
wait(lambda: focused() == "shortcut-accept")
press(Qt.Key.Key_Return)
check(idle() and keys("app.find") == ["Super+F9", "Super+D"] and keys("desktop.show") == [], "it can be taken over")
only("go back")
check(harness.search(window(), "item.text === 'Super+D is used by \"Find\".'", "true"), "the loser says who has it")
click("add desktop.show")
press(Qt.Key.Key_D, SUPER)
wait(lambda: focused() == "shortcut-accept")
press(Qt.Key.Key_Return)
check(idle() and keys("desktop.show") == ["Super+D"] and keys("app.find") == ["Super+F9"], "and can take it back")

# --- removing, resetting, moving ------------------------------------------------------
only("find")
focus("app.find=Super+F9")
press(Qt.Key.Key_Delete)
check(idle() and keys("app.find") == [], "Delete removes a shortcut")
check(wait(lambda: exists("reset app.find")), "a changed action can be reset")
click("reset app.find")
check(idle() and keys("app.find") == ["Super+F"] and "app.find" not in OWN.read_text(), "a reset removes the line")
QTest.qWait(500)  # not a double click on the button that was here
click("remove app.find=Super+F")
check(idle() and keys("app.find") == [], "the cross removes it too")
focus("add app.find")
press(Qt.Key.Key_Down)
check(focused() == "app.find-next=Super+G", "Down goes to the next action")
press(Qt.Key.Key_Up)
press(Qt.Key.Key_Up)
check(js("activeFocusItem.Accessible.name", window()) == "Search by name or keys", "Up from the first goes to the search")
only("")
click("shortcut-changed-only")
QTest.qWait(80)
check(exists("add app.find") and not exists("add app.save"), "only changed ones can be shown")
click("shortcut-changed-only")
focus("add session.lock")
QTest.qWait(80)
place = harness.search(window(), "item.objectName === 'add session.lock'", "item.mapToItem(null, 0, 0)")
check(0 < place.y() < window().height(), "what has the focus scrolls into view")

# --- the file is changed elsewhere ----------------------------------------------------
(DIR / "settings.conf").write_text("# by hand\napp.save = Super+F7\n")
check(wait(lambda: keys("app.save") == ["Super+F7"]), "an outside edit appears")
check(idle() and "changed on disk" in js("settings.notice") and js("settings.canApply"), "and is announced, with Apply")
check("F7" not in FRAGMENT.read_text(), "nothing was generated yet")
js("settings.apply()")
check(idle() and 'tom.bind("SUPER + F7", "app.save"' in FRAGMENT.read_text(), "Apply generates it")

js("shortcutEditor.watched = []")
OWN.write_text("app.save = Super+F6\n")
js("shortcutEditor.set('app.save', ['Super+F8'])")
check(idle() and keys("app.save") == ["Super+F6"], "a newer file is not overwritten")
check("not saved" in js("settings.notice"), "and the window says so")

OWN.write_text("app.save = S\n")
js("shortcutEditor.refresh()")
check(idle() and len(js("shortcutEditor.data.errors")) == 1, "a mistake in the file is shown")
shoot("shortcuts-mistake")
js("shortcutEditor.set('app.open', ['Super+F8'])")
check(idle() and "settings.conf:1" in js("settings.error") and OWN.read_text() == "app.save = S\n", "and stops changes")
js("shortcutEditor.set('app.save', ['Super+F8'])")
check(idle() and OWN.read_text() == "app.save = Super+F8\n", "until its action is given a shortcut")

# --- preset and page reset ------------------------------------------------------------
js("settings.set('keyboard.shortcut-preset', 'classic')")
check(idle() and keys("window.fullscreen") == ["Super+F"], "the preset changes the list")
check(js("settings.notice") == "", "without a notice")
js("settings.askReset()")
check([row["title"] for row in js("settings.question.rows")] == ["Shortcut preset", "Save"], "a page reset lists both")
QTest.qWait(80)
shoot("shortcuts-reset")
js("settings.answer(true)")
check(idle() and js("shortcutEditor.data.preset") == "modern" and keys("app.save") == ["Super+S"], "and resets both")
check(FRAGMENT.read_text() == (harness.REPO / "config/hypr/bindings.lua").read_text(), "the bindings are the shipped ones again")
check(len(list(DIR.glob("settings.conf.bak.*"))) == 1, "a backup is kept")

js("settings.open('sound')")
check(js("shortcutEditor.active") is False and js("shortcutEditor.watched.length") == 0, "leaving the page stops watching")
finish()
