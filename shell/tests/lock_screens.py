"""The lock on several screens, against stubs; see harness.py.

Usage: lock_screens.py <repository> <temporary directory> [<screenshot directory>]
"""

from PySide6.QtCore import Qt
from PySide6.QtTest import QTest

import harness
from harness import check, finish, js, name, names, panels, quickshell, shoot, wait

LEFT = {"name": "left", "width": 1920, "height": 1080}
RIGHT = {"name": "right", "width": 1080, "height": 1920}
SMALL = {"name": "small", "width": 1024, "height": 600}


def windows():
    return {js("screen.name", w): w for w in panels() if name(w) == "lock"}


def find(screen, item, member):
    return harness.search(windows()[screen], f"item.objectName === '{item}'", member)


def asks(screen):
    """Whether this screen shows the password field, once it has faded in or out."""
    QTest.qWait(200)
    return find(screen, "lock-person", "[item.opacity]")[0] == 1


def asking():
    return [screen for screen in sorted(windows()) if asks(screen)]


def activate(screen):
    windows()[screen].requestActivate()
    return wait(lambda: windows()[screen].isActive())


def type_in(screen, text):
    for letter in text:
        QTest.keyClick(windows()[screen], letter)


def phase():
    return js("lock.state.phase")


def lock():
    js("lock.lock()")
    return wait(lambda: phase() == "locked")


def fits(screen):
    """Clock and person are on the screen and do not overlap."""
    window = windows()[screen]
    clock = find(screen, "lock-time", "item.parent.mapToItem(null, 0, 0, item.parent.width, item.parent.height)")
    person = find(screen, "lock-person", "item.mapToItem(null, 0, 0, item.width, item.height)")
    inside = all(r.left() >= 0 and r.top() >= 0 and r.right() <= window.width() and r.bottom() <= window.height()
                 for r in (clock, person))
    middle = abs(person.center().x() - window.width() / 2) <= 1
    return inside and middle and clock.bottom() <= person.top()


# --- two screens ----------------------------------------------------------------
quickshell.plug(LEFT, RIGHT)
check(lock() and sorted(windows()) == ["left", "right"], "every screen is covered")
check(all((w.width(), w.height()) == (s["width"], s["height"]) for s in (LEFT, RIGHT) for w in [windows()[s["name"]]]),
      "each cover has the size of its screen")
check(fits("left") and fits("right"), "clock and password fit, also on a rotated screen")
check(len(asking()) == 1, "one screen asks for the password")
activate("left")
check(asking() == ["left"], "the one with the keyboard")
check(all(find(s, "lock-password", "item.focus") for s in windows()), "the other is ready to be typed in")
shoot("lock-two")

type_in("left", "cat")
activate("right")
check(asking() == ["right"], "it moves with the keyboard")
check(find("right", "lock-password", "item.text") == "cat", "and keeps what was typed")
type_in("right", "x")
QTest.keyClick(windows()["right"], Qt.Key.Key_Return)
check(wait(lambda: phase() == "locked" and js("lock.failures") == 1), "a wrong password counts once, not once a screen")
check(sorted(windows()) == ["left", "right"], "and both stay covered")

# --- plugging and unplugging while locked -----------------------------------------
type_in("right", "cat")
quickshell.plug(LEFT)
check(wait(lambda: sorted(windows()) == ["left"]), "a screen can be unplugged")
check(phase() == "locked" and js("lock.screens.length") == 1, "the session stays locked")
check(asking() == ["left"], "the one that is left asks")
check(find("left", "lock-password", "item.text") == "cat", "with what was typed")
quickshell.plug(LEFT, SMALL)
check(wait(lambda: sorted(windows()) == ["left", "small"]), "a new screen is covered")
check(len(asking()) == 1, "and still only one asks")
activate("left")
check(fits("small"), "everything fits on a small one")
quickshell.plug()
check(wait(lambda: not windows()) and phase() == "locked" and js("lock.main") is None, "without any screen it is still locked")
quickshell.plug(RIGHT)
check(wait(lambda: sorted(windows()) == ["right"]) and asking() == ["right"], "and the next screen asks again")

# --- typing where the field is not shown -------------------------------------------
quickshell.plug(RIGHT, LEFT)
wait(lambda: len(windows()) == 2)
activate("left")
js("lock.main = lock.screens[0]")
check(asking() == ["right"], "(the wrong screen asks)")
type_in("left", "n")
check(asking() == ["left"], "typing brings the field to that screen")
type_in("left", "ap")
QTest.keyClick(windows()["left"], Qt.Key.Key_Return)
check(wait(lambda: phase() == "unlocked") and wait(lambda: not windows()), "the password frees every screen")
check(js("lock.screens.length") == 0, "nothing is left of the covers")

# --- other sizes ------------------------------------------------------------------
for width, height in ((640, 480), (800, 600), (1366, 768), (2560, 1080), (3840, 2160), (480, 800), (5120, 1440)):
    quickshell.plug({"name": "odd", "width": width, "height": height})
    lock()
    QTest.qWait(50)
    check(fits("odd"), f"everything fits on {width} x {height}")
    if (width, height) == (640, 480):
        shoot("lock-tiny")
    js("lock.finish()")
    wait(lambda: not windows())
finish()
