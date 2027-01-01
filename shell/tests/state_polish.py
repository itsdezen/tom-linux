"""State notices across the shell against stubs; see harness.py.

Checks the shared StateNotice rendering for empty notifications, Help's no-match state, the empty app
catalog, the Settings Updates page reading state, and the Wi-Fi and Bluetooth
unavailable states. Needs the desktop entries written by
s0-shell-state-polish.sh.

Usage: state_polish.py <repository> <temporary directory> [<screenshot directory>]
"""

from PySide6.QtCore import Qt
from PySide6.QtTest import QTest

import harness
from harness import check, finish, js, key, name, names, panels, search, shoot, wait


def panel(surface):
    return next(w for w in panels() if name(w) == "tom-" + surface)


def window(title):
    return next((w for w in panels() if w.title() == title), None)


def shows(win, text):
    return search(win, f"typeof item.text === 'string' && item.text.indexOf({text!r}) >= 0", "true") is True


def visible_state(win, kind):
    return search(win, f"item.kind === {kind!r} && item.visible === true", "true") is True


# --- empty notification history --------------------------------------------------
check(js("notifications.count") == 0, "the shell starts without notifications")
js("surfaces.open('notification-center', null)")
check(wait(lambda: "tom-notification-center" in names()), "the notification center opens")
day = panel("notification-center")
check(wait(lambda: shows(day, "No notifications")), "an empty history says so")
check(visible_state(day, "empty"), "with the shared empty state row")
shoot("state-notifications")
js("surfaces.close()")

# --- Help: a search without results --------------------------------------------
check(js("help.open('start')") == "start", "Help opens")
check(wait(lambda: window("Help") is not None), "the Help window opens")
helpw = window("Help")
helpw.requestActivate()
wait(helpw.isActive)
for letter in "zzzz":
    QTest.keyClick(helpw, letter)
QTest.qWait(80)
check(wait(lambda: shows(helpw, "Nothing found")), "Help search with no match says so")
check(visible_state(helpw, "empty"), "with the shared empty state row")
js("help.close()")
check(wait(lambda: window("Help") is None), "Help closes")

# --- Install Software: empty catalog -------------------------------------------
check(js("catalog.open('')") == "all", "Install Software opens")
check(wait(lambda: window("Install Software") is not None), "the Install Software window opens")
catalogw = window("Install Software")
check(wait(lambda: shows(catalogw, "The catalog is still empty")), "an empty catalog says so")
check(visible_state(catalogw, "empty"), "with the shared empty state row")
shoot("state-catalog-empty")
js("catalog.close()")
check(wait(lambda: window("Install Software") is None), "Install Software closes")

# --- Settings: Updates reads its data ------------------------------------------
check(js("settings.open('updates')") == "updates", "Settings opens at Updates")
check(wait(lambda: window("Settings") is not None), "the Settings window opens")
check(wait(lambda: js("updates.data !== null")), "Updates finishes reading")
updatesw = window("Settings")
check(wait(lambda: shows(updatesw, "Not checked yet")), "the ready Updates page shows its state")
check(not visible_state(updatesw, "loading"), "and no longer shows a reading state")
shoot("state-settings-updates-ready")
js("settings.close()")

# --- Pickers: Wi-Fi and Bluetooth unavailable states ---------------------------
check(js("surfaces.open('wifi', null)") == "action-center", "the Wi-Fi page opens")
check(wait(lambda: "tom-action-center" in names()), "the Wi-Fi panel opens")
js("network.toggleWifi()")
check(wait(lambda: js("network.wifiEnabled") is False), "Wi-Fi can be turned off")
center = panel("action-center")
check(wait(lambda: shows(center, "Wi-Fi is off")), "the Wi-Fi picker reports it")
check(visible_state(center, "unavailable"), "with the shared unavailable state row")
shoot("state-wifi-off")
js("network.toggleWifi()")
check(wait(lambda: js("network.wifiEnabled") is True), "Wi-Fi can be turned back on")
js("surfaces.close()")

check(js("surfaces.open('bluetooth', null)") == "action-center", "the Bluetooth page opens")
check(wait(lambda: "tom-action-center" in names()), "the Bluetooth panel opens")
js("bluetooth.toggle()")
check(wait(lambda: js("bluetooth.enabled") is False), "Bluetooth can be turned off")
center = panel("action-center")
check(wait(lambda: shows(center, "Bluetooth is off")), "the Bluetooth picker reports it")
check(visible_state(center, "unavailable"), "with the shared unavailable state row")
shoot("state-bluetooth-off")
js("bluetooth.toggle()")
check(wait(lambda: js("bluetooth.enabled") is True), "Bluetooth can be turned back on")
js("surfaces.close()")

finish()
