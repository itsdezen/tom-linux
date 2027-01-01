"""Lock and unlock against stubs with a stand-in for PAM; see harness.py.

Usage: lock.py <repository> <temporary directory> [<screenshot directory>]
"""

import os
from pathlib import Path

from PySide6.QtCore import Qt
from PySide6.QtTest import QTest

from harness import TMP, check, contrast, finish, js, name, names, panels, quickshell, shoot, tom, wait

MARKER = Path(os.environ["XDG_RUNTIME_DIR"]) / "tom-locked"
LOGIN = TMP / "login-events"


def surface():
    return next(w for w in panels() if name(w) == "lock")


def read(item, member):
    """A property of a named item, found in QML: PySide loses such items."""
    return js("(function find(item) { if (item.objectName === '%s') return item; for (const child of item.children) "
              "{ const found = find(child); if (found) return found } return null })(sessionLock.window.contentItem).%s"
              % (item, member))


def typed():
    return read("lock-password", "text")


def hint():
    return read("lock-hint", "text")


def enter(text):
    window = surface()
    window.requestActivate()
    wait(lambda: read("lock-password", "activeFocus"))
    for letter in text:
        QTest.keyClick(window, letter)
    QTest.keyClick(window, Qt.Key.Key_Return)


def login(line):
    with LOGIN.open("a") as file:
        file.write(line + "\n")


def phase():
    return js("lock.state.phase")


def lock():
    js("lock.lock()")
    return wait(lambda: phase() == "locked")


check(phase() == "unlocked" and "lock" not in names(), "the session starts unlocked")
js("surfaces.open('action-center', null)")
js("actions.run('session.lock')")
check(phase() == "locking", "locking waits for the compositor")
check(js("surfaces.current") == "", "open panels close")
check(["hyprctl", "switchxkblayout", "all", "0"] in quickshell.commands, "the password starts with the first keyboard layout")
check(wait(lambda: phase() == "locked"), "the compositor's answer completes the lock")
check(MARKER.read_text() == "session-1", "the locked session is on record")
check(wait(lambda: read("lock-password", "activeFocus")), "the password field has the focus")
check(js("lock.userName") != "" and js("lock.initials") != "?", "the user is named")
shoot("lock")

# --- wrong answers never open -------------------------------------------------
QTest.keyClick(surface(), Qt.Key.Key_Return)
check(phase() == "locked" and js("lock.failures") == 0, "an empty password is not tried")
enter("wrong")
check(phase() == "checking" and hint() == "Checking…", "the password is being checked")
QTest.keyClick(surface(), "x")
check(typed() == "wrong", "nothing can be typed meanwhile")
check(wait(lambda: phase() == "locked") and js("lock.failures") == 1, "a wrong password keeps the lock")
check(hint() == "Incorrect password." and typed() == "", "it says so and empties the field")
check(js("sessionLock.locked") is True and "lock" in names(), "the screen stays covered")
shoot("lock-wrong")
for theme in ("tom-light", "tom-dark"):
    tom("theme", "set", theme)
    wait(lambda: js("theme.id") == theme)
    QTest.qWait(300)
    if theme == "tom-light":
        shoot("lock-wrong-light")
    seen = contrast(surface(), "item.objectName === 'lock-hint'")
    check(js("theme.id") == theme and seen >= 4.5, f"it can be read on the wallpaper in {theme}: {seen:.1f}")
enter("error")
check(wait(lambda: phase() == "locked") and js("lock.failures") == 1, "a broken check is not a wrong password")
check("could not be checked" in hint(), "and says so")
for _ in range(2):
    enter("wrong")
    wait(lambda: phase() == "locked")
check(js("lock.wait") > 0 and "Try again in" in hint(), "after three wrong passwords there is a pause")
before = js("lock.failures")
enter("catnap")
check(phase() == "locked" and js("lock.failures") == before, "even the right password has to wait")
shoot("lock-wait")
js("lock.state = Object.assign({}, lock.state, { retryAt: 0 })")
check(wait(lambda: js("lock.wait") == 0), "the pause ends")
enter("lockout")
check(wait(lambda: "2 minutes" in hint()), "a lockout by PAM is explained")
js("lock.state = Object.assign({}, lock.state, { retryAt: 0 })")
wait(lambda: js("lock.wait") == 0)

# --- caps lock ----------------------------------------------------------------
QTest.keyClick(surface(), Qt.Key.Key_Escape)
js("lock.state = Object.assign({}, lock.state, { message: '' })")
js("lock.typed('A', false)")
check(hint() == "Caps Lock is on", "capitals without Shift show that Caps Lock is on")
js("lock.typed('a', false)")
check(hint() == "", "and small letters that it is off")

# --- the way out ----------------------------------------------------------------
check(js("['surfaces', 'actions', 'settings'].every(name => typeof root[name].unlock === 'undefined')") is True,
      "nothing else offers to unlock")
enter("catnap")
check(wait(lambda: phase() == "unlocked"), "the right password unlocks")
check(wait(lambda: "lock" not in names()) and MARKER.read_text() == "", "the screens are free and the record is gone")
check(js("lock.password") == "", "the password is forgotten")

# --- other ways in ----------------------------------------------------------------
login("/org/freedesktop/login1/session/_32: org.freedesktop.login1.Session.Lock ()")
QTest.qWait(200)
check(phase() == "unlocked", "another session's request is ignored")
login("/org/freedesktop/login1/session/_31: org.freedesktop.login1.Session.Lock ()")
check(wait(lambda: phase() == "locked"), "loginctl lock-session locks")
login("/org/freedesktop/login1/session/_31: org.freedesktop.login1.Session.Unlock ()")
check(wait(lambda: phase() == "unlocked"), "loginctl unlock-session unlocks")

check(wait(lambda: (TMP / "inhibit").exists()), "sleep is held back while awake")
login("/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (true,)")
check(wait(lambda: phase() == "locked"), "going to sleep locks")
check(wait(lambda: not (TMP / "inhibit").exists()), "and lets the computer sleep once locked")
login("/org/freedesktop/login1: org.freedesktop.login1.Manager.PrepareForSleep (false,)")
check(wait(lambda: (TMP / "inhibit").exists()), "after waking, sleep is held back again")
check(phase() == "locked", "and the screen is still locked")
tom("style", "set", "sleek")
check(wait(lambda: js("style.id") == "sleek") and phase() == "locked" and "lock" in names(), "changing the style keeps the lock")
shoot("lock-sleek")
enter("catnap")
check(wait(lambda: phase() == "unlocked"), "it unlocks as before")

os.environ["HYPRLAND_INSTANCE_SIGNATURE"] = "test"
js("lock.darken()")
check(["hyprctl", "dispatch", 'hl.dsp.dpms({ action = "disable" })'] in quickshell.commands, "the screens can be turned off")

js("sessionLock.refuses = true")
js("lock.lock()")
check(wait(lambda: phase() == "unlocked"), "a refused lock does not pretend")
check(any("notify-send" in command and "The screen is NOT locked" in command for command in quickshell.commands), "and is reported")
js("sessionLock.refuses = false")

# --- idle -------------------------------------------------------------------------
check(js("config.user.lockAfter") == 10, "the screen locks after ten minutes by default")
tom("settings", "set", "power.lock-after", "0")
check(wait(lambda: js("config.user.lockAfter") == 0), "it can be turned off")

finish()
