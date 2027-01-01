"""Use the Action Center against stubs and stand-ins for programs; see harness.py.

Usage: action_center.py <repository> <temporary directory> [<screenshot directory>]
"""

import json

from PySide6.QtCore import Q_ARG, QMetaObject, Qt
from PySide6.QtTest import QTest

from harness import HOME, TMP, check, click, finish, js, key, name, names, panels, quickshell, search, shoot, tom, wait

CONTROLS = ("(function all(item) { if (!item.visible || !item.enabled) return []; var found = item.activeFocusOnTab ? [item] : [];"
            " for (var i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i])); return found })(contentItem)")
KEYS = {"up": Qt.Key.Key_Up, "down": Qt.Key.Key_Down, "left": Qt.Key.Key_Left, "right": Qt.Key.Key_Right}


def panel(surface="action-center"):
    return next(w for w in panels() if name(w) == "tom-" + surface)


def press(text, surface="action-center"):
    QTest.qWait(80)
    return click(panel(surface), f"item.activeFocusOnTab && item.Accessible.name === '{text}'")


def shows(text, surface="action-center"):
    return search(panel(surface), f"typeof item.text === 'string' && item.text.indexOf('{text}') >= 0", "true") is True


def reopen(surface="action-center"):
    js("surfaces.close()")
    js(f"surfaces.open('{surface}', null)")
    QTest.qWait(120)


def focused():
    return js(CONTROLS + ".findIndex(function(item) { return item.activeFocus })", panel())


def send(app, summary, urgency=1):
    server = js("notifications.children[0]")
    QMetaObject.invokeMethod(server, "send", Qt.ConnectionType.DirectConnection,
                             *[Q_ARG("QVariant", value) for value in (app, summary, urgency)])


def calls(program):
    path = TMP / "calls"
    return [line for line in path.read_text().splitlines() if line.startswith(program)] if path.exists() else []


wait(lambda: js("controls.hasPowerMode"))
reopen()
check(wait(lambda: js("controls.hasRadios") and js("controls.hasBrightness")), "radios and the backlight are found")
QTest.qWait(150)
shoot("action-center-full")

# --- switches ------------------------------------------------------------------
check(press("Do Not Disturb, Off") and js("notifications.doNotDisturb") is True, "Do Not Disturb is a switch")
press("Do Not Disturb, On")
check(js("notifications.doNotDisturb") is False, "that goes both ways")
press("Wi-Fi, Home")
check(js("network.wifiEnabled") is False and shows("Wi-Fi"), "a click on a tile switches it")
press("Wi-Fi, Off")
press("Bluetooth, Cat Ears")
check(js("bluetooth.enabled") is False, "Bluetooth too")
press("Bluetooth, Off")
check(press("Airplane Mode, Off") and wait(lambda: js("controls.airplane") is True), "airplane mode turns every radio off")
check((TMP / "radios").read_text().split() == ["blocked", "blocked", "blocked"], "for real, as far as rfkill says")
press("Airplane Mode, On")
check(wait(lambda: js("controls.airplane") is False), "and back")
check((TMP / "radios").read_text().split() == ["unblocked", "unblocked", "blocked"], "but a radio that was off before stays off")
press("Night Light, Off")
check(quickshell.commands[-1][1:] == ["settings", "set", "displays.night-light", "true"], "night light is a setting")
tom("settings", "set", "displays.night-light", "true")
check(wait(lambda: calls("hyprsunset -t 4000")), "which starts hyprsunset")
tom("settings", "set", "displays.night-light-warmth", "3000")
check(wait(lambda: calls("hyprsunset -t 3000")) and len(calls("hyprsunset ended")) == 1, "a new color temperature starts it anew")
tom("settings", "set", "displays.night-light", "false")
check(wait(lambda: len(calls("hyprsunset ended")) == 2), "and ends it")

# --- levels ----------------------------------------------------------------------
check(abs(js("controls.brightness") - 0.5) < 0.01, "the brightness is read")
for step in range(30):
    js(f"controls.setBrightness({0.9 - step / 100})")
check(abs(js("controls.brightness") - 0.61) < 0.001, "the slider follows at once")
check(wait(lambda: (TMP / "backlight").read_text().strip() == "61"), "the last value wins")
check(len(calls("brightnessctl -q")) < 10, "without a program for each step")
js("controls.setBrightness(0)")
check(wait(lambda: (TMP / "backlight").read_text().strip() == "1"), "the screen never goes fully dark")
press("Turn the microphone off")
check(js("audio.inputMuted") is True, "the microphone can be turned off")

# --- media --------------------------------------------------------------------------
check(shows("Nap Song") and shows("The Cats"), "what plays is shown, not what is paused")
press("Next track")
check(js("media.player.skipped") == 1, "next")
press("Pause")
check(js("media.playing") is False and js("media.title") == "Nap Song", "a paused player stays")
check(press("Play") and js("media.playing") is True, "and goes on")
check(js("media.run('play')") is True and js("media.playing") is False, "the media keys pause")
check(js("media.run('next')") is True and js("media.player.skipped") == 2, "skip")
check(js("media.run('stop')") is False, "and know nothing else")
js("media.toggle()")

# --- system row -----------------------------------------------------------------------
check(not shows("update"), "without updates nothing is said")
(HOME / ".local/state/tom").mkdir(parents=True, exist_ok=True)
(HOME / ".local/state/tom/updates.json").write_text(json.dumps({"count": 3}))
reopen()
check(wait(lambda: js("controls.updates") == 3) and press("3 updates"), "available updates are counted")
check(js("settings.page") == "updates", "and lead to the updates page")
js("settings.close()")
reopen()
press("Restart\u2026") or press("Restart")
check(js("surfaces.current") == "confirm", "restarting asks first")
key(Qt.Key.Key_Escape)
reopen()
press("Lock")
check(js("lock.state.phase") != "unlocked" and js("surfaces.current") == "", "the lock button locks")
js("lock.state = Object.assign({}, lock.state, { phase: 'unlocked' })")
QTest.qWait(100)
reopen()
press("Settings")
check(js("settings.page") != "" and js("surfaces.current") == "", "Settings opens")
js("settings.close()")

# --- notifications -----------------------------------------------------------------------
for sent in (("Mail", "First"), ("Chat", "Second"), ("Mail", "Third")):
    send(*sent)
reopen("notification-center")
check(shows("Mail (2)", "notification-center"), "notifications are grouped")
shoot("action-center-notifications")
press("Clear Mail", "notification-center")
check(js("notifications.groups.map(g => g.app)") == ["Chat"], "a group can be cleared")
press("Clear all", "notification-center")
check(js("notifications.count") == 0 and shows("No notifications", "notification-center"), "and all of them")

# --- keyboard ---------------------------------------------------------------------------
send("Mail", "First")
send("Mail", "Second")
reopen()
unnamed = js(CONTROLS + ".filter(function(item) { return !item.Accessible.name }).length", panel())
total = js(CONTROLS + ".length", panel())
check(unnamed == 0 and total > 20, "every control has a name for screen readers")
check(focused() == 0, "the first control has the focus")
seen, queue = {0: []}, [0]
while queue:
    here = queue.pop(0)
    for step, code in KEYS.items():
        if step in ("left", "right") and js(CONTROLS + f"[{here}].Accessible.role === Accessible.Slider", panel()):
            continue
        js(CONTROLS + f"[{here}].forceActiveFocus()", panel())
        QTest.keyClick(panel(), code)
        there = focused()
        if there not in seen:
            seen[there] = seen[here] + [step]
            queue.append(there)
missing = js(CONTROLS + ".map(function(item) { return String(item.Accessible.name) })", panel())
beside = ("Mute", "Unmute", "Sound devices", "Turn the microphone on", "Turn the microphone off")
unseen = [missing[i] for i in range(total) if i not in seen and missing[i] not in beside]
check(not unseen, "arrow keys reach every control but those beside sliders" + "".join("; not " + text for text in unseen))
js(CONTROLS + "[0].forceActiveFocus()", panel())
tabbed = set()
for _ in range(total):
    tabbed.add(focused())
    QTest.keyClick(panel(), Qt.Key.Key_Tab)
check(len(tabbed) == total, "and Tab reaches all of them")
js(CONTROLS + ".find(function(item) { return item.Accessible.name === 'Volume' }).forceActiveFocus()", panel())
QTest.keyClick(panel(), Qt.Key.Key_Space)
check(js("audio.muted") is True, "Space on the volume mutes")
js(CONTROLS + f"[{total - 1}].forceActiveFocus()", panel())
check(search(panel(), "item.activeFocus && item.activeFocusOnTab",
             "item.mapToItem(null, 0, item.height).y <= contentItem.height && item.mapToItem(null, 0, 0).y >= 0") is True, "the focused control is scrolled into view")
reopen()
key(Qt.Key.Key_Space)
check(js("network.wifiEnabled") is False, "Space switches the focused tile")
key(Qt.Key.Key_Return)
check(js("network.wifiEnabled") is True, "and so does Enter")

# --- calendar and the other style --------------------------------------------------------
tom("style", "set", "sleek")
wait(lambda: "tom-dock" in names())
reopen("notification-center")
label = lambda: search(panel("notification-center"), "item.objectName === 'calendar-month'", "item.label")
now = label()
press("Next month", "notification-center")
check(label() != now, "the calendar turns pages")
click(panel("notification-center"), "item.objectName === 'calendar-month'")
check(label() == now, "and returns to today")
check(shows("Mail (2)", "notification-center"), "with the notifications below")
shoot("sleek-day")
js("surfaces.close()")

finish()
