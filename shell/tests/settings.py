"""Use the Settings window against stubs, with the real `tom` and real files.

Usage: settings.py <repository> <temporary directory> [<screenshot directory>]
"""

import json

from PySide6.QtCore import QPoint, Qt
from PySide6.QtTest import QTest

import harness
from harness import HOME, check, finish, js, names, panels, quickshell, shoot, tom, wait

CONFIG = HOME / ".config/tom"


def bar():
    return next(w for w in panels() if harness.name(w) == "tom-bar")


def bar_search(condition, result):
    return harness.search(bar(), condition, result)


def window():
    return next((w for w in panels() if w.title() == "Settings"), None)


def search(condition, result):
    return harness.search(window(), condition, result)


def locate(name):
    return search(f"item.objectName === '{name}'", "item.mapToItem(null, item.width / 2, item.height / 2)")


def click(name):
    """Click the control with this name; False if it is not on the page."""
    return harness.click(window(), f"item.objectName === '{name}'")


def choose(key, value):
    """Open a popup choice and pick its row, as a person does."""
    if not click(key):
        return False
    if not wait(lambda: harness.search(window(), "item.objectName === 'option-list'", "true"), 5):
        return False
    QTest.qWait(40)
    return harness.click(window(), f"item.objectName === '{key}={value}'")


def press(code):
    # A new dock or bar may have become the active window.
    window().requestActivate()
    wait(lambda: window().isActive())
    QTest.keyClick(window(), code)
    QTest.qWait(30)


def write(text):
    for letter in text:
        QTest.keyClick(window(), letter)
    QTest.qWait(30)


def idle():
    QTest.qWait(150)
    return wait(lambda: not js("settings.busy") and js("settings.reading !== null"), 20)


def value(key):
    return js(f"settings.data.settings.find(s => s.key === '{key}').value")


def shown(key):
    """The value the page shows for a setting."""
    return search(f"item.item && item.item.key === '{key}'", "String(item.item.value)")


def shows(text):
    return search(f"typeof item.text === 'string' && item.text.indexOf({json.dumps(text)}) >= 0", "true") is True


# --- opening ------------------------------------------------------------------
check(js("settings.open('nope')") == "" and window() is None, "an unknown page opens nothing")
js("actions.run('settings')")
check(window() is not None and js("settings.page") == "appearance", "the menu opens Settings at its first page")
check(idle(), "settings are read")
check(shows("Advanced settings"), "appearance keeps uncommon settings behind Advanced")
check(not shows("Interface font") and not shows("Dock icon size"), "so the page opens with the common rows only")
search("item.objectName === 'settings-advanced'", "(item.clicked(), true)")
QTest.qWait(100)
check(shows("Interface font") and shows("Dock icon size"), "one click opens the advanced rows")
search("item.objectName === 'settings-advanced'", "(item.clicked(), true)")
QTest.qWait(100)
check(not shows("Interface font"), "and another closes them again")
js("settings.open('appearance.font')")
check(idle() and shows("Interface font"), "a deep link opens the advanced rows it needs")
js("settings.open('appearance')")
QTest.qWait(60)
shoot("settings-appearance")
for page in js("settings.registry.pages.map(p => p.id)"):
    check(js(f"settings.open('{page}')") == page, f"{page} opens")
    QTest.qWait(40)
check(js("settings.open('trackpad')") == "mouse", "an alias opens its page")
shoot("settings-mouse")
check("settings.keyboard" in js("actions.leaves.map(a => a.id)"), "global search offers the pages")

# --- search and keys ----------------------------------------------------------
write("super")
press(Qt.Key.Key_Return)
check(js("settings.page") == "keyboard" and js("settings.key") == "keyboard.super-position", "search and Enter lead to a setting")
QTest.qWait(100)
shoot("settings-search")
press(Qt.Key.Key_Escape)
press(Qt.Key.Key_Down)
check(js("settings.page") == "shortcuts", "Escape clears the search and Down turns the page")

# --- changing -----------------------------------------------------------------
js("settings.open('keyboard')")
QTest.qWait(50)
check(harness.pick(window(), "keyboard.layout", "alban", "al"), "the layout list finds what is typed")
check(idle() and value("keyboard.layout") == "al", "a click changes the layout")
check((CONFIG / "keyboard.conf").read_text() == "layout = al\n", "the change is in keyboard.conf")
js("settings.open('keyboard.super-position')")
QTest.qWait(100)
choose("keyboard.super-position", "win")
check(idle() and "super-position = win" in (CONFIG / "keyboard.conf").read_text(), "Super position goes through its command")
fragment = HOME / ".local/state/tom/current/keyboard/hyprland.lua"
check("super-position = win" in fragment.read_text(), "and generates the keyboard fragment")
check(js("settings.notice") == "" and js("settings.error") == "", "own changes are not reported as foreign")

js("settings.set('keyboard.repeat-rate', 30); settings.set('keyboard.repeat-rate', 35); settings.set('keyboard.repeat-rate', 40)")
check(js("settings.pending['keyboard.repeat-rate']") == 40, "a change shows before it is saved")
check(idle() and value("keyboard.repeat-rate") == 40, "the last of several quick changes wins")

# A slider must survive the readings that its own changes cause.
js("settings.open('keyboard.repeat-rate')")
QTest.qWait(100)
slider = locate("keyboard.repeat-rate").toPoint()
QTest.mousePress(window(), Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, slider)
check(idle() and value("keyboard.repeat-rate") == 55, "pressing a slider moves it")
QTest.mouseMove(window(), slider + QPoint(60, 0))
check(idle() and value("keyboard.repeat-rate") == 80, "and it can be dragged on after a save")
QTest.mouseRelease(window(), Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, slider + QPoint(60, 0))

js("settings.open('apps')")
check(wait(lambda: js("apps.terminals.length") == 2), "installed terminals are listed for the default terminal")
QTest.qWait(80)
check(shows("Foot"), "Applications shows the friendly name of the current terminal")
check(harness.click(window(), "item.objectName === 'apps.terminal'"), "the terminal popup opens")
check(wait(lambda: harness.search(window(), "item.objectName === 'option-list'", "true")), "with its list")
check(harness.search(window(), "item.objectName === 'option-list'", "item.found.map(o => o.label).join(', ')") == "Foot, Test Term",
      "the popup lists friendly names")
check(harness.click(window(), "item.objectName === 'apps.terminal=test-term'"), "an installed terminal can be chosen")
check(idle() and value("apps.terminal") == "test-term", "choosing an installed terminal saves its program")
check(json.loads((CONFIG / "shell.json").read_text())["terminal"] == "test-term", "and writes shell.json")
js("settings.reset('apps.terminal')")
check(idle() and shown("apps.terminal") == "foot", "a single setting can be reset")

# --- default apps and file associations ---------------------------------------
MIMEAPPS = HOME / ".config/mimeapps.list"
check(wait(lambda: js("apps.browsers.length") == 2 and js("apps.editors.length") >= 1
                 and js("apps.fileManagers.length") >= 1 and js("apps.images.length") >= 1
                 and js("apps.documents.length") >= 1 and js("apps.archives.length") >= 1
                 and js("apps.audio.length") >= 1 and js("apps.video.length") >= 1),
      "installed desktop entries are listed for defaults and file associations")
check(shows("Web browser") and shows("Text editor") and shows("File manager")
      and shows("File associations") and shows("Archives") and shows("Video"),
      "Applications shows the default apps and file associations")
check(shows("~/.config/mimeapps.list"), "the standard mimeapps.list is shown as a config file")
check(shown("apps.browser") == "firefox.desktop" and shown("apps.editor") == "org.gnome.TextEditor.desktop",
      "defaults come from the base apps when no system override exists")
check(search("item.item && item.item.key === 'apps.browser'", "item.item.options.map(o => o.label).join(', ')")
      == "Firefox, Test Browser", "browsers use names from desktop entries, not app ids")
choose("apps.browser", "test-browser.desktop")
check(idle() and value("apps.browser") == "test-browser.desktop", "choosing a browser saves its desktop id")
mimeapps = MIMEAPPS.read_text()
check(all(f"{kind}=test-browser.desktop" in mimeapps for kind in
          ("text/html", "application/xhtml+xml", "x-scheme-handler/http", "x-scheme-handler/https")),
      "the browser writes the standard web types to mimeapps.list")
choose("apps.audio", "vlc.desktop")
check(idle() and value("apps.audio") == "vlc.desktop" and "audio/mpeg=vlc.desktop" in MIMEAPPS.read_text(),
      "choosing an audio app writes its association")
choose("apps.video", "vlc.desktop")
check(idle() and value("apps.video") == "vlc.desktop" and "video/mp4=vlc.desktop" in MIMEAPPS.read_text(),
      "choosing a video app writes its association")
js("settings.reset('apps.browser')")
check(idle() and value("apps.browser") == "firefox.desktop"
      and "x-scheme-handler/http=" not in MIMEAPPS.read_text(),
      "resetting a default app removes its user entries")
js("settings.set('apps.editor', 'org.gnome.TextEditor.desktop')")
check(idle() and value("apps.editor") == "org.gnome.TextEditor.desktop",
      "a default app can be set explicitly")
js("settings.askReset()")
QTest.qWait(60)
check("Text editor" in js("settings.question.rows.map(r => r.title)"), "page reset lists the changed app rows")
js("settings.answer(true)")
check(idle() and value("apps.editor") == "org.gnome.TextEditor.desktop"
      and value("apps.audio") is None and "audio/mpeg=" not in MIMEAPPS.read_text(),
      "page reset clears the associations to their defaults")
check(len(list((HOME / ".config").glob("mimeapps.list.bak.*"))) == 1, "page reset keeps a backup of mimeapps.list")

# --- appearance through the window --------------------------------------------
js("settings.open('appearance')")
QTest.qWait(50)
check(shows("Light, dark, accent, glass and menu bar."), "Appearance summarizes what the page still offers")
shown_keys = js("settings.data.settings.filter(s => s.page === 'appearance' && !s.hidden).map(s => s.key)")
check("appearance.mode" in shown_keys and "appearance.accent" in shown_keys
      and "appearance.glass" in shown_keys and "appearance.menu-bar-background" in shown_keys
      and "appearance.menu-bar-battery-percent" in shown_keys
      and "appearance.style" not in shown_keys and "appearance.theme" not in shown_keys,
      "Appearance has light/dark, accent, the menu bar background and battery percentage, with no style or theme picker")
js("settings.set('appearance.style', 'sleek')")
check(idle() and wait(lambda: js("style.id") == "sleek"), "a style can still change through the command")
check(window() is not None and "tom-dock" in names(), "Settings stays open when the style changes")
choose("appearance.mode", "dark")
check(idle() and wait(lambda: js("theme.id") == "tom-dark"), "dark mode recolors the desktop")
js("settings.set('appearance.accent', '#4a7fc1')")
check(idle() and wait(lambda: js("theme.colors.accent") == "#4a7fc1"), "an accent recolors the desktop")
check(not js("settings.lists.themes.some(t => t.id === 'tom-dark-custom')"), "without a copy of the theme")
check(harness.search(window(), "item.objectName === 'appearance.glass'", "true") is not None, "Appearance has the glass intensity slider")
before_glass = js("skin.material.panel.opacity")
js("settings.set('appearance.glass', 100)")
check(idle() and wait(lambda: js("skin.material.panel.opacity") > before_glass), "glass intensity changes the material live")
check(json.loads((CONFIG / "shell.json").read_text())["appearance"]["glass"] == 100, "and is stored in shell.json")
js("settings.reset('appearance.glass')")
check(idle() and value("appearance.glass") == 50 and wait(lambda: abs(js("skin.material.panel.opacity") - before_glass) < 0.01), "and resets to the default glass")
check(js("skin.barBackground") is False, "the menu bar has no background by default")
js("settings.set('appearance.menu-bar-background', true)")
check(idle() and wait(lambda: js("skin.barBackground") is True), "the menu bar background turns on live")
check(json.loads((CONFIG / "shell.json").read_text())["appearance"]["menu_bar_background"] is True, "and is stored in shell.json")
js("settings.set('appearance.menu-bar-background', false)")
check(idle() and wait(lambda: js("skin.barBackground") is False), "and turns off live")
js("settings.reset('appearance.menu-bar-background')")
check(idle() and value("appearance.menu-bar-background") is False, "reset returns it to the clear default")
check(js("config.user.menuBarBatteryPercent") is False
      and bar_search("item.objectName === 'bar-battery' && item.label === ''", "true") is True,
      "the battery percentage is hidden by default")
js("settings.set('appearance.menu-bar-battery-percent', true)")
check(idle() and wait(lambda: js("config.user.menuBarBatteryPercent") is True), "the battery percentage turns on live")
check(json.loads((CONFIG / "shell.json").read_text())["appearance"]["menu_bar_battery_percent"] is True,
      "and is stored in shell.json")
check(wait(lambda: bar_search("item.objectName === 'bar-battery' && item.label === '72%'", "true") is True),
      "the menu bar shows the battery percentage")
js("settings.reset('appearance.menu-bar-battery-percent')")
check(idle() and value("appearance.menu-bar-battery-percent") is False
      and wait(lambda: bar_search("item.objectName === 'bar-battery' && item.label === ''", "true") is True),
      "reset hides the battery percentage again")
js("settings.set('appearance.menu-bar-battery-percent', true)")
check(idle() and wait(lambda: bar_search("item.objectName === 'bar-battery' && item.label === '72%'", "true") is True),
      "shown again for the bar checks")
BATTERY = """(function() {
  var glyph = null, label = null
  ;(function walk(part) {
    if (part.paths && part.visible) glyph = part
    if (part.textFormat !== undefined && part.text === "72%") label = part
    for (var i = 0; i < part.children.length; i++) walk(part.children[i])
  })(item)
  function center(part) { var at = part.mapToItem(null, 0, 0); return [at.x + part.width / 2, at.y + part.height / 2] }
  return JSON.stringify({ declared: item.glyphSize, drawn: glyph.size, glyph: center(glyph), label: center(label), button: center(item) })
})()"""
battery_box = json.loads(bar_search("item.objectName === 'bar-battery'", BATTERY))
check(battery_box["declared"] == 19 and battery_box["drawn"] == 19 and battery_box["drawn"] > 15,
      f"the battery glyph is larger than the other bar glyphs: {battery_box}")
check(abs(battery_box["glyph"][1] - battery_box["button"][1]) < 0.6
      and abs(battery_box["label"][1] - battery_box["glyph"][1]) < 0.6,
      f"the battery glyph and percentage share one vertical center: {battery_box}")
from PySide6.QtCore import QUrl
from PySide6.QtQml import QQmlComponent
part = QQmlComponent(harness.engine)
part.setData(b"import QtQuick; import Quickshell.Services.UPower; QtObject { property var target: UPower }", QUrl())
upower = part.create()
part.setParent(harness.engine)
upower.setParent(harness.engine)
check(upower is not None, "the battery stub can be controlled")
js("target.percentage = 0.23; target.state = 2", upower)
check(wait(lambda: js("battery.level") == 0.23 and js("battery.charging") is False), "the battery level changes")
check(wait(lambda: bar_search("item.objectName === 'bar-battery'", "item.glyph + ' ' + item.label") == "battery-25 23%"),
      "the battery icon and percentage follow the level live")
js("target.percentage = 0.5; target.state = 1", upower)
check(wait(lambda: bar_search("item.objectName === 'bar-battery'", "item.glyph + ' ' + item.label") == "battery-charging 50%"),
      "and charging updates the glyph live")
js("target.percentage = 0.1; target.state = 2", upower)
check(wait(lambda: bar_search("item.objectName === 'bar-battery'", "String(item.tint)") == js("String(theme.colors.red)")),
      "a low battery keeps its red tint")
js("target.percentage = 0.72; target.state = 2", upower)
check(wait(lambda: bar_search("item.objectName === 'bar-battery'", "item.label") == "72%"), "and back to the fixture level")
js("settings.set('dock.icon-size', 64)")
check(idle() and wait(lambda: js("config.user.dockIconSize") == 64), "dock size reaches the shell")
shoot("settings-changed")

# --- fixed default skin --------------------------------------------------
SKIN = HOME / ".local/state/tom/current/style/skin.json"
js("settings.open('appearance')")
QTest.qWait(100)
page_keys = js("settings.view.settings.filter(s => s.page === 'appearance').map(s => s.key)")
removed = ("appearance.roundness", "appearance.radius.window", "appearance.radius.panel",
           "appearance.radius.control", "appearance.radius.dock", "appearance.transparency",
           "appearance.blur", "appearance.shadows", "appearance.motion")
check(all(key not in page_keys for key in removed), "Shape and Effects controls are gone")
check(js("skin.radius.window") == 14 and js("skin.radius.panel") == 14 and js("skin.radius.dock") == 18,
      "the fixed default corners apply")
check(json.loads(SKIN.read_text())["window"]["border"] == 0, "windows are borderless")
before = SKIN.read_text()
js("settings.set('appearance.roundness', 0)")
check(idle() and js("settings.error") != "" and SKIN.read_text() == before,
      "a removed shape setting is refused and changes nothing")
js("settings.open('appearance')")
QTest.qWait(80)

# --- external edits -----------------------------------------------------------
js("settings.open('keyboard')")
QTest.qWait(50)
(CONFIG / "keyboard.conf").write_text("# by hand\nlayout = de\n")
check(wait(lambda: value("keyboard.layout") == "de"), "an outside edit appears")
check("keyboard.conf changed on disk" in js("settings.notice") and js("settings.canApply"), "and is announced, with Apply")
shoot("settings-external")
js("settings.apply()")
check(idle() and "altwin" not in fragment.read_text(), "Apply regenerates what depends on it")

# Both sides change before the watcher has fired: the file wins.
js("settings.watched = []")
(CONFIG / "keyboard.conf").write_text("layout = fr\n")
js("settings.set('keyboard.layout', 'us')")
check(idle() and value("keyboard.layout") == "fr", "a newer file is not overwritten")
check("not saved" in js("settings.notice"), "and the window says so")

js("settings.set('keyboard.layout', 'NOPE')")
check(idle() and "layout code" in js("settings.error"), "a rejected value is explained")
check(shown("keyboard.layout") == "fr", "and the old value is shown again")

# --- reset --------------------------------------------------------------------
js("settings.open('appearance')")
js("settings.askReset()")
QTest.qWait(80)
check("Dock icon size" in js("settings.question.rows.map(r => r.title)"), "a page reset lists what changes")
shoot("settings-reset")
press(Qt.Key.Key_Return)
check(js("settings.question") is None and idle() and value("dock.icon-size") == 64, "Enter on the question cancels")
js("settings.askReset(); settings.answer(true)")
check(idle() and wait(lambda: js("style.id") == "classic" and js("theme.id") == "tom-dark"), "a confirmed reset returns to the defaults")
check(json.loads((CONFIG / "shell.json").read_text()) == {}, "and empties the page's keys")
check(len(list(CONFIG.glob("shell.json.bak.*"))) == 1, "and keeps a backup")

# --- links, closing -----------------------------------------------------------
js(f"settings.openFile('{CONFIG}/shell.json')")
check(quickshell.commands[-1] == ["xdg-open", f"{CONFIG}/shell.json"], "a config file opens in the default editor")
js("settings.copy('nmtui')")
check(quickshell.clipboard == "nmtui", "commands can be copied")
for page in ("sound", "network", "power", "about", "apps", "date-time"):
    js(f"settings.open('{page}')")
    QTest.qWait(40)
    shoot(f"settings-{page}")
window().close()
QTest.qWait(50)
check(js("settings.active") is False and window() is None, "closing the window closes Settings")
check(js("settings.watched.length") == 0, "and stops watching the files")
finish()
