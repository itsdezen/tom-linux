"""Run the shell and both styles against stubs; see harness.py.

Usage: render.py <repository> <temporary directory> [<screenshot directory>]
"""

import json

from PySide6.QtCore import Q_ARG, QMetaObject, QPoint, Qt
from PySide6.QtTest import QTest

from harness import TMP, check, contrast, finish, js, key, name, names, panels, quickshell, search, shoot, tom, wait

CLIPS = TMP / "run/tom-clipboard/db"


def surfaces(style, expected):
    for asked, opened in expected.items():
        check(js(f"surfaces.open('{asked}', null)") == opened, f"{style}: {asked} opens {opened}")
        QTest.qWait(30)
        check(("tom-" + opened) in names(), f"{style}: {opened} has a window")
        shoot(f"{style}-{asked}")
        key(Qt.Key.Key_Escape)
        check(js("surfaces.current") == "", f"{style}: Escape closes {opened}")


check(js("style.id") == "classic" and js("theme.id") == "tom-dark", "shipped defaults apply before any selection")
check("Welcome to Tom" not in [w.title() for w in panels()], "a done welcome record keeps Welcome closed at login")
check(wait(lambda: js("apps.list.length") == 6), "installed apps are listed")
check("ghost" not in js("apps.list.map(a => a.id)"), "an app whose program is missing is not listed")
check(set(js("apps.launcherApps.map(a => a.id)")) == {"files", "web", "foot", "tom-settings"},
      "the launcher lists everyday apps only, while the full list keeps every installed app")
check(len(js("apps.list")) == 6 and js("apps.launcherApps.map(a => a.id)").count("editor") == 0,
      "an editor and a terminal tool stay out of the launcher only")
check(js("windows.activeName") == "Web Browser", "the active window is matched to its app")
check(wait(lambda: js("actions.themes.length") >= 2 and js("actions.styles.length") == 2), "themes and styles are listed")
tom("settings", "set", "dock.autohide", "false")
check(wait(lambda: js("skin.layout.dock.autohide") is True and js("config.user.dockAutohide") is False),
      "the dock can be shown for its checks")
EVERY = ("menu", "launcher", "search", "action-center", "notification-center")
surfaces("classic", {name: name for name in EVERY})

js("surfaces.open('launcher', null)")
QTest.qWait(50)
key(None, "monitor")
QTest.qWait(40)
check(js("surfaces.current") == "launcher", "the launcher search does not offer terminal tools")
for _ in range(7):
    key(Qt.Key.Key_Backspace)
key(None, "files")
key(Qt.Key.Key_Return)
check(quickshell.commands[-1:] == [["files"]], "typing and Enter start a launcher app")
check(js("surfaces.current") == "", "starting an app closes the launcher")
js("surfaces.open('search', null)")
QTest.qWait(50)
key(None, "monitor")
key(Qt.Key.Key_Return)
check(quickshell.commands[-1:] == [["foot", "monitor"]], "global search still finds terminal tools and starts them in the terminal")
check(js("surfaces.current") == "", "starting an app closes search")
check(js("apps.launch('ghost')") is False, "a ghost app cannot be started")

js("actions.run('session.shutdown')")
QTest.qWait(50)
check(js("surfaces.current") == "confirm", "shutting down asks first")
shoot("classic-confirm")
seen = contrast(next(w for w in panels() if name(w) == "tom-confirm"), "item.text === 'Shut Down' && !item.font.bold")
check(seen >= 4.5, f"the red button can be read: {seen:.1f}")
before = len(quickshell.commands)
key(Qt.Key.Key_Return)
check(js("surfaces.current") == "" and len(quickshell.commands) == before, "Enter on the question cancels")

js("actions.run('appearance.dark')")
check(quickshell.commands[-1][1:] == ["settings", "set", "appearance.mode", "dark"], "appearance is set through the tom command")

server = js("notifications.children[0]")
for sent in (("Mail", "First", 1), ("Chat", "Second", 1), ("Mail", "Third", 2)):
    QMetaObject.invokeMethod(server, "send", Qt.ConnectionType.DirectConnection, 
                              *[Q_ARG("QVariant", value) for value in sent])
QTest.qWait(50)
check(js("notifications.count") == 3 and "tom-toasts" in names(), "notifications pop up and are kept")
toasts = next(w for w in panels() if name(w) == "tom-toasts")
TIMES = "(function all(i) { var r = i.item && i.duration !== undefined ? [i] : []; for (var k = 0; k < i.children.length; k++) r = r.concat(all(i.children[k])); return r })(contentItem)"
js(TIMES + "[0].objectName = 'first'", toasts)
QMetaObject.invokeMethod(server, "send", Qt.ConnectionType.DirectConnection, *[Q_ARG("QVariant", value) for value in ("Chat", "Fourth", 1)])
QTest.qWait(50)
check(js(TIMES + ".map(c => c.objectName + c.item.summary)", toasts) == ["firstFirst", "Second", "Third", "Fourth"], "another one leaves those there, and their time, alone")
RUNNING = TIMES + "[0].data.length, (function timer(i) { for (var k = 0; k < i.data.length; k++) if (i.data[k].interval !== undefined && i.data[k].running !== undefined) return i.data[k].running })(" + TIMES + "[0])"
check(js(RUNNING, toasts) is True, "a pop-up goes by itself")
over = js(TIMES + "[0].mapToItem(null, 60, 20)", toasts).toPoint()
QTest.mouseMove(toasts, over)
check(wait(lambda: js(RUNNING, toasts) is False, 2), "but not while the pointer is on it")
QTest.mouseMove(toasts, QPoint(1, toasts.height() - 1))
check(wait(lambda: js(RUNNING, toasts) is True, 2), "and its time starts anew when the pointer leaves")
js("notifications.history[3].dismiss()")
check(js(TIMES + ".length", toasts) == 3, "and goes when it is dismissed")
check(search(toasts, "item.textFormat !== undefined && item.text === 'Plain text body'", "true"), "markup is not shown")
check(js("notifications.groups.map(g => g.app)") == ["Mail", "Chat"], "notifications are grouped by app")
shoot("classic-toasts")

# --- a click on a notification, and those that come behind a panel ---------------
js("surfaces.open('search', null)")
QTest.qWait(50)
check(js(RUNNING, toasts) is False, "behind a panel the time of a pop-up stands still")
js("surfaces.close()")
check(js(RUNNING, toasts) is True, "and starts when it can be seen")
MAIL = "notifications.history.find(n => n.summary === '%s')"
check(js(MAIL % "First" + " !== undefined") and len(js("notifications.toasts")) == 3, "all are popped up")
QMetaObject.invokeMethod(server, "send", Qt.ConnectionType.DirectConnection, *[Q_ARG("QVariant", value) for value in ("Post", "Click me", 1)])
QTest.qWait(80)
check(js("notifications.toasts.length") == 4, "one more comes")
body = search(toasts, "item.objectName === 'notification-open' && item.parent.item.summary === 'Click me'", "item.mapToItem(null, item.width / 2, 12)")
QTest.mouseClick(toasts, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, body.toPoint())
check(wait(lambda: js("chosen", server) == "Click me default", 2), "a click on a notification does what its sender offers")
check(js("notifications.count") == 3, "and it is done with")
QMetaObject.invokeMethod(server, "send", Qt.ConnectionType.DirectConnection, *[Q_ARG("QVariant", value) for value in ("Web Browser", "Plain one", 1)])
QTest.qWait(50)
js("notifications.history[3].actions = []")
check(js("notifications.target(notifications.history[3]).window !== null"), "without an offer it is the window of the app")
check(js("notifications.activate(notifications.history[3])") is True and js("notifications.count") == 3, "which comes forward")
js("surfaces.open('notification-center', null)")
QTest.qWait(50)
js("surfaces.close()")
QTest.qWait(50)
check(js("notifications.toasts.length") == 0 and js("notifications.count") == 3, "what was seen in the list does not pop up again")
js("notifications.setDoNotDisturb(true)")
check((TMP / "run/tom-do-not-disturb").read_text() == "on", "Do Not Disturb is remembered for a shell that starts again")
js("notifications.setDoNotDisturb(false)")
check((TMP / "run/tom-do-not-disturb").read_text() == "", "and so is its end")

js("settings.open('appearance')")
check(wait(lambda: any(w.title() == "Settings" for w in panels())), "Settings opens")
bar, dock, settings = (next(w for w in panels() if name(w) == n) for n in ("tom-bar", "tom-dock", "window"))
tom("style", "set", "sleek")
check(wait(lambda: js("style.id") == "sleek" and "tom-dock" in names()), "tom style set switches the running shell")
check(names().count("tom-bar") == 1 and any(w is bar for w in panels()), "with the same bar")
check(names().count("tom-dock") == 1 and any(w is dock for w in panels()), "and the same dock")
check(any(w is settings for w in panels()), "and Settings stays open")
js("settings.close()")
check(js("theme.id") == "tom-light", "the style's default theme applies")
check(js("notifications.count") == 3, "notifications survive the switch")
shoot("sleek")
surfaces("sleek", {name: name for name in EVERY})

bar = next(w for w in panels() if name(w) == "tom-bar")
QTest.mouseClick(bar, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, QPoint(70, 15))
QTest.qWait(50)
popup = next((w for w in panels() if name(w) == "popup"), None)
check(popup is not None, "clicking the app's name opens its menu")
if popup:
    shoot("sleek-app-menu")
    QTest.mouseClick(popup, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, QPoint(40, 6 + 28 + 14))
    QTest.qWait(50)
    check(js("windows.activeHandle.closed") is True, "Close Window closes the active window")
    check("popup" not in names(), "choosing an item closes the menu")


# --- a card for levels, and panels below their items ---------------------------------
QTest.qWait(1100)
check(js("osd.show('volume')") is True and "tom-osd" in names(), "levels show in this style, too")
level = next(w for w in panels() if name(w) == "tom-osd")
check(js("card && anchors.top && anchors.right && !anchors.bottom", level) is True, "as a card in the top right corner")
shoot("sleek-osd-volume")
CLOCK = "item.objectName === 'bar-clock'"
place = search(bar, CLOCK, "item.mapToItem(null, item.width / 2, item.height / 2)").toPoint()
QTest.mouseClick(bar, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, place)
QTest.qWait(60)
check(js("surfaces.current") == "notification-center" and abs(js("surfaces.at") - place.x()) < 2,
      "a panel knows the item that opened it")
shoot("sleek-panel-at-item")
seen = contrast(next(w for w in panels() if name(w) == "tom-notification-center"),
                "item.contentWidth !== undefined && item.parent.modelData && item.parent.modelData.inside === false")
check(seen >= 4.5, f"the days of the months around can be read: {seen:.1f}")
js("surfaces.close()")

# --- menus of the tray and the dock, tooltips -------------------------------------
def popup_menu():
    return next((w for w in panels() if name(w) == "popup"), None)


def rows(window):
    return search(window, "item.objectName === 'menu'", "item.entries.map(e => e.separator ? '-' : e.title)")


def press(code):
    popup_menu().requestActivate()
    QTest.keyClick(popup_menu(), code)
    QTest.qWait(40)


def pointer(window, condition, button=Qt.MouseButton.LeftButton):
    place = search(window, condition, "item.mapToItem(null, item.width / 2, item.height / 2)").toPoint()
    QTest.mouseClick(window, button, Qt.KeyboardModifier.NoModifier, place)
    QTest.qWait(60)


tray = "item.objectName === 'tray-sync'"
check(search(bar, "item.objectName === 'tray-fcitx'", "true") is None,
      "the input method's own keyboard tray item is hidden behind the input-source badge")
check(search(bar, tray, "true") is True, "other tray apps stay in the bar")
done = lambda: search(bar, "item.item && item.item.id === 'sync'", "item.item.done()")
pointer(bar, tray)
pointer(bar, tray, Qt.MouseButton.MiddleButton)
check(done() == ["activate", "secondary"], "a click activates a tray app, a middle click does its second action")
pointer(bar, tray, Qt.MouseButton.RightButton)
check(rows(popup_menu()) == ["Paused", "-", "Start at login", "Folders", "Quit Sync"], "a right click opens its menu like every other")
shoot("sleek-tray-menu")
state = "item.objectName === 'menu'"
check(search(popup_menu(), state, "item.selected") == 2, "disabled rows and lines are passed over")
press(Qt.Key.Key_F)
press(Qt.Key.Key_Right)
check(rows(popup_menu()) == ["Documents", "Pictures"], "typing finds a row, Right enters a submenu")
press(Qt.Key.Key_Escape)
check(rows(popup_menu())[0] == "Paused", "Escape goes back")
press(Qt.Key.Key_End)
press(Qt.Key.Key_Return)
check(popup_menu() is None and done()[-1] == "Quit Sync", "Enter chooses and closes")

dock = next(w for w in panels() if name(w) == "tom-dock")
pointer(dock, "item.objectName === 'dock-web'", Qt.MouseButton.RightButton)
check("New Window" in rows(popup_menu()) and "Quit" in rows(popup_menu()), "a dock app has a menu with its windows")
names_at = search(popup_menu(), "item.objectName === 'menu'", """(function all(item) {
  var found = item.textFormat !== undefined && item.text && item.x > 0 ? [Math.round(item.mapToItem(null, 0, 0).x)] : []
  for (var i = 0; i < item.children.length; i++) if (item.children[i].visible) found = found.concat(all(item.children[i]))
  return found
})(item)""")
check(len(names_at) > 3 and len(set(names_at)) == 1, f"whose names stand below each other: {names_at}")
shoot("sleek-dock-menu")
press(Qt.Key.Key_Escape)
check(popup_menu() is None, "which Escape closes")
place = search(dock, "item.objectName === 'dock-web'", "item.mapToItem(null, item.width / 2, item.height / 2)").toPoint()
QTest.mouseMove(dock, QPoint(4, 60))
QTest.mouseMove(dock, place)
check(wait(lambda: "tooltip" in names(), 2), "resting on an item shows its name")
shoot("sleek-tooltip")
QTest.mouseMove(dock, QPoint(4, 2))
check(wait(lambda: "tooltip" not in names(), 2), "until the pointer leaves")

js("notifications.clear()")
QTest.qWait(50)
check(js("notifications.count") == 0 and "tom-toasts" not in names(), "clearing removes notifications and pop-ups")

js("config.savePins(['editor', 'not-installed'])")
check(wait(lambda: js("config.user.pinned") == ["editor", "not-installed"]), "dock pins are saved and read back")
tom("theme", "set", "tom-dark")
check(wait(lambda: js("theme.id") == "tom-dark"), "tom theme set recolors the running shell")

js("surfaces.toggle('shortcuts')")
check(wait(lambda: js("shortcuts.groups.length") == 11), "the cheat sheet reads the shortcuts from tom")
check(js("shortcuts.error") == "" and js("shortcuts.preset") == "modern", "it shows the preset in use")
QTest.qWait(50)
shoot("shortcuts")
js("surfaces.toggle('shortcuts')")
check(js("surfaces.current") == "", "the shortcut that opens the cheat sheet closes it")

# --- the skin -------------------------------------------------------------------
SKIN = TMP / "home/.local/state/tom/current/style/skin.json"
SETTINGS = TMP / "home/.config/tom/shell.json"
CARD = "item.floating === true"


def corner(surface, condition=CARD):
    js(f"surfaces.open('{surface}', null)")
    QTest.qWait(30)
    window = next(w for w in panels() if name(w) == "tom-" + surface)
    value = search(window, condition, "item.radius")
    js("surfaces.close()")
    return value


check(js("skin.values.style") == "sleek" and corner("menu") == 14, "panels have the fixed default corners")
changed = json.loads(SKIN.read_text())
changed["layout"]["dock"].update(position="left", launcher="off", indicator="line")
changed["layout"]["bar"].update(position="bottom", start=["menu", "workspaces"],
                                 end=[item for item in changed["layout"]["bar"]["end"] if item != "workspaces"])
good = SKIN.read_text()
bar = next(w for w in panels() if name(w) == "tom-bar")
SKIN.write_text(json.dumps(changed))
check(wait(lambda: js("skin.layout.dock.position") == "left"), "the layout is data")
dock = next(w for w in panels() if name(w) == "tom-dock")
check(search(dock, "item.objectName === 'dock-shelf'", "item.height > item.width") and search(dock, "item.objectName === 'dock-launcher'", "true") is None, "the same dock stands at the side, without its button")
check(any(w is bar for w in panels()), "and the bar is the one that was there")
js("surfaces.open('menu', null)")
QTest.qWait(30)
menu = next(w for w in panels() if name(w) == "tom-menu")
check(search(menu, CARD, "item.y + item.height") < menu.height() - js("skin.layout.bar.height"), "panels open above a bar at the bottom")
SKIN.write_text(good)
check(wait(lambda: js("skin.layout.dock.position") == "bottom") and js("surfaces.current") == "", "another layout closes the open panel")

js("skin.preview('appearance.roundness', 200)")
check(corner("menu") == 28, "a legacy preview shows at once")
js("skin.preview('appearance.radius.panel', 5)")
check(corner("menu") == 5, "a radius of its own wins")
check(js("skin.previewed") == {"appearance.roundness": 200, "appearance.radius.panel": 5}, "previews add up")
js("skin.endPreview()")
check(corner("menu") == 14, "and leaves nothing behind")
kept = SETTINGS.read_text()
SETTINGS.write_text(json.dumps({**json.loads(kept), "appearance": {"roundness": 0, "motion": "none"}}))
tom("theme", "apply")
check(wait(lambda: js("skin.shape.roundness") == 0), "what the renderer wrote reaches the shell")
check(corner("menu") == 0 and js("skin.pill(20)") == 0 and js("skin.icon(64)") == 0, "square corners are square everywhere")
check(js("skin.motion.normal") == 0, "without motion nothing takes time")
good = SKIN.read_text()
SKIN.write_text('{"layout": 7, "source": {"shape"')
check(wait(lambda: js("skin.shape.roundness") == 100) and corner("menu") == 14, "a damaged file gives a working desktop")
SKIN.write_text(good)
SETTINGS.write_text(kept)
tom("theme", "apply")
check(wait(lambda: js("skin.values.style") == "sleek" and js("skin.shape.roundness") == 100), "and a repaired one is read again")

# --- emoji ----------------------------------------------------------------------
js("surfaces.toggle('emoji')")
check(wait(lambda: "tom-emoji" in names()), "the emoji picker opens")
picker = next(w for w in panels() if name(w) == "tom-emoji")
grid = "item.objectName === 'emoji-grid'"
check(search(picker, grid, "item.count") > 1800, "with every emoji")
QTest.qWait(50)
shoot("emoji")
for letter in "cat":
    key(getattr(Qt.Key, "Key_" + letter.upper()), letter)
check(0 < search(picker, grid, "item.count") < 60, "typing narrows them")
first = search(picker, grid, "item.model[1].e")
key(Qt.Key.Key_Right)
key(Qt.Key.Key_Return)
check(js("surfaces.current") == "", "choosing one closes the picker")
check(any(c[0] == "bash" and c[1].endswith("/shell/emoji/insert.sh") and c[2] == first for c in quickshell.commands), "and inserts the one next to the first")

# --- screenshot options and recording --------------------------------------------
js("surfaces.toggle('capture')")
check(wait(lambda: "tom-capture" in names()), "the screenshot options open")
QTest.qWait(50)
shoot("capture")
key(Qt.Key.Key_Escape)
check(js("surfaces.current") == "", "Escape closes them instead of leading to the menu")
js("capture.programs = ['grim', 'slurp', 'wl-copy', 'wf-recorder']; actions.run('capture.region')")
check(any(c[0] == "bash" and c[1].endswith("/capture.sh") and c[2] == "region" for c in quickshell.commands), "a choice runs")
js("capture.file = '/tmp/x.mp4'")
bar = next(w for w in panels() if name(w) == "tom-bar")
check(search(bar, "item.objectName === 'bar-recording'", "true") is True, "the bar shows that the screen is recorded")
js("capture.file = ''")
check(search(bar, "item.objectName === 'bar-recording'", "true") is None, "and nothing otherwise")

check(wait(lambda: not CLIPS.exists()),
      "a clipboard history that was turned off meanwhile is gone after the start")
CLIPS.touch()

# --- clipboard history --------------------------------------------------------------
js("clipboard.installed = true; surfaces.toggle('clipboard')")
check(wait(lambda: "tom-clipboard" in names()), "the clipboard history opens")
clips = next(w for w in panels() if name(w) == "tom-clipboard")
check(search(clips, "item.objectName === 'clipboard-on'", "true") is True, "it is off, and can be turned on")
shoot("clipboard-off")
key(Qt.Key.Key_Return)
check([js("actions.tom"), "settings", "set", "keyboard.clipboard-history", "true"] in quickshell.commands, "through the setting")
js("clipboard.installed = false")
tom("settings", "set", "keyboard.clipboard-history", "true")
check(wait(lambda: js("clipboard.enabled")), "the setting reaches the shell")
js("surfaces.toggle('clipboard')")
clips = next(w for w in panels() if name(w) == "tom-clipboard")
check(search(clips, "item.objectName === 'clipboard-on'", "true") is None, "without cliphist nothing can be turned on")
js("surfaces.close(); clipboard.installed = true; surfaces.toggle('clipboard')")
QTest.qWait(100)
clips = next(w for w in panels() if name(w) == "tom-clipboard")
js("clipboard.rows = [{ id: '7', text: 'Hello', size: '' }, { id: '6', text: 'x', size: '2 \u00d7 2' }]")
check(wait(lambda: search(clips, "item.objectName === 'clipboard-list'", "item.count") == 2), "what was copied is listed")
shoot("clipboard")
key(Qt.Key.Key_Down)
key(Qt.Key.Key_Return)
check(any(c[1].endswith("/paste-copied.sh") and c[3] == "6" for c in quickshell.commands if len(c) == 4), "Return pastes the chosen one")
tom("settings", "set", "keyboard.clipboard-history", "false")
check(wait(lambda: not CLIPS.exists()), "turning it off forgets everything")
js("surfaces.close()")

finish()
