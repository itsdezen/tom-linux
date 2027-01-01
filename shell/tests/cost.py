"""What the shell keeps in memory and does while nothing happens; see harness.py.

Closed panels must be gone, and a desktop at rest must not draw or run commands.
The times are of this computer without a GPU; they are printed, not judged.
Usage: cost.py <repository> <temporary directory>
"""

import time

from PySide6.QtCore import QEvent, QCoreApplication, QObject, QTimer
from PySide6.QtQuick import QQuickItem
from PySide6.QtTest import QTest

import harness
from harness import app, check, finish, js, names, panels, quickshell, wait

# These stay; everything else is made when it opens.
KEPT = {"tom-bar", "tom-dock", "tom-wallpaper"}


def settle():
    QTest.qWait(120)
    js("gc()")
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)
    QTest.qWait(30)


def items():
    """Every item of every window, shown or not."""
    def count(item):
        return 1 + sum(count(child) for child in item.childItems())
    return sum(count(window.contentItem()) for window in app.allWindows() if hasattr(window, "contentItem"))


wait(lambda: js("apps.list.length") > 0 and js("actions.styles.length") > 0 and js("controls.hasBrightness"))
QTest.qWait(1500)
settle()
windows, kept = len(app.allWindows()), items()
check(set(names()) == KEPT, f"at rest only the bar, the dock and the wallpaper are shown: {sorted(names())}")
print(f"# the shell loads in {harness.START * 1000:.0f} ms, then has {windows} windows and {kept} items")

# --- nothing happens ------------------------------------------------------------
drawn, commands = [], len(quickshell.commands)
for window in panels():
    window.afterRendering.connect(lambda: drawn.append(1))
timers = [t for t in harness.shell.findChildren(QObject) if t.metaObject().className().startswith("QQmlTimer")]
QTest.qWait(3000)
check(len(drawn) <= 2, f"a desktop at rest is not drawn again and again: {len(drawn)} frames in 3 s")
ticking = [t for t in timers if t.property("running")]
check(len(timers) >= 10 and not ticking, f"none of the {len(timers)} timers of the services runs: {len(ticking)} {[(t.objectName(), t.property('interval'), t.property('repeat')) for t in ticking]}")
check(len(quickshell.commands) == commands, "and no command is started")

# --- panels and windows come and go ---------------------------------------------
opens = {surface: (f"surfaces.open('{surface}', null)", "surfaces.close()") for surface in
         ("menu", "launcher", "search", "action-center", "notification-center", "calendar", "overview", "shortcuts", "emoji", "clipboard", "capture")}
opens |= {window: (f"{window}.open('')", f"{window}.close()") for window in ("settings", "help", "catalog")}
opens["welcome"] = ("welcome.open()", "welcome.close()")
for what, (come, go) in opens.items():
    # Once to load it, then what a second time costs and leaves.
    js(come)
    QTest.qWait(150)
    js(go)
    settle()
    before = len(app.allWindows()), items()
    start = time.monotonic()
    js(come)
    app.processEvents()
    spent = time.monotonic() - start
    QTest.qWait(150)
    size = items() - before[1]
    js(go)
    settle()
    after = len(app.allWindows()), items()
    check(size > 0 and after == before and before[0] == windows, f"{what} is gone when it is closed: {before} and {after}")
    print(f"# {what} opens in {spent * 1000:.0f} ms with {size} items")
settle()
check(abs(items() - kept) <= 5, f"in the end the desktop is as large as before: {kept} and {items()} items")
finish()
