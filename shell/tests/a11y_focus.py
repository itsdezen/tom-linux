"""Keyboard focus, Escape and focus rings across the shell; see harness.py.

Checks the menu (focus, arrow/Home/End selection, submenu Escape back,
Space activation and a visible focus ring), the overlay confirm dialog (Cancel
initial focus, dialog role/name, Escape cancels), Settings (search/button focus
rings, Escape closing, reset-question Cancel focus + Escape + focus return),
Help, Install Software and Welcome (initial focus, focus rings, Escape close),
and the active-app menu (first-entry focus, Up/Down, Escape close).
Needs the desktop entries written by s0-shell-a11y-focus.sh.

Usage: a11y_focus.py <repository> <temporary directory> [<screenshot directory>]
"""

import json

from PySide6.QtCore import QPoint, Qt
from PySide6.QtTest import QTest

import harness
from harness import check, finish, js, key, name, names, panels, quickshell, search, shoot, tom, wait


def panel(surface):
    return next(w for w in panels() if name(w) == "tom-" + surface)


def window(title):
    return next((w for w in panels() if w.title() == title), None)


def shows(win, text):
    return search(win, f"typeof item.text === 'string' && item.text.indexOf({json.dumps(text)}) >= 0", "true") is True


def click(win, condition):
    place = search(win, condition, "item.mapToItem(null, item.width / 2, item.height / 2)")
    if place is None:
        return False
    QTest.mouseClick(win, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, place.toPoint())
    QTest.qWait(40)
    return True


def focus(win, condition):
    return search(win, condition, "(item.forceActiveFocus(), true)") is True


def press(win, code):
    win.requestActivate()
    wait(win.isActive)
    QTest.keyClick(win, code)
    QTest.qWait(60)


def focused_name(win):
    return search(win, "item.activeFocus", "String(item.objectName || item.Accessible.name || '')")


def idle_settings():
    QTest.qWait(150)
    return wait(lambda: not js("settings.busy") and js("settings.reading !== null"), 20)


# --- menu: focus, selection, submenu Escape, Space, focus ring -----------------
# Submenus appear once themes are read.
check(wait(lambda: js("actions.themes.length > 0")), "the menu is complete")
js("surfaces.open('menu', null)")
check(wait(lambda: "tom-menu" in names()), "the menu opens")
menu = panel("menu")
check(wait(lambda: search(menu, "item.objectName === 'menu-panel'", "item.activeFocus") is True), "the menu takes the keyboard")
check(search(menu, "item.objectName === 'menu-panel'", "item.selected") == 0, "selection starts at the first item")
key(Qt.Key.Key_Down)
check(search(menu, "item.objectName === 'menu-panel'", "item.selected") == 1, "Down moves the menu selection")
key(Qt.Key.Key_Up)
check(search(menu, "item.objectName === 'menu-panel'", "item.selected") == 0, "Up moves it back")
key(Qt.Key.Key_End)
check(search(menu, "item.objectName === 'menu-panel'", "item.selected") == js("actions.tree.length - 1"), "End selects the last item")
key(Qt.Key.Key_Home)
check(search(menu, "item.objectName === 'menu-panel'", "item.selected") == 0, "Home selects the first item")
check(search(menu, "item.highlighted === true && item.border !== undefined && item.border.width === 0", "true") is True,
      "the selected menu row uses its selection fill without an active border")
for _ in range(5):
    key(Qt.Key.Key_Down)
check(search(menu, "item.objectName === 'menu-panel'", "item.selected") == 5, "five steps reach the Appearance submenu")
key(Qt.Key.Key_Right)
check(search(menu, "item.objectName === 'menu-panel'", "item.group") == "appearance", "Right opens the submenu")
check(search(menu, "item.objectName === 'menu-panel'", "item.selected") == 0, "the submenu starts at its first item")
shoot("a11y-menu-submenu")
key(Qt.Key.Key_Escape)
check(js("surfaces.current") == "menu" and search(menu, "item.objectName === 'menu-panel'", "item.group") == "",
      "Escape goes back from the submenu to the menu")
key(Qt.Key.Key_Home)
key(Qt.Key.Key_Space)
check(wait(lambda: js("surfaces.current") == "launcher"), "Space activates the selected menu item")
key(Qt.Key.Key_Escape)
check(wait(lambda: js("surfaces.current") == ""), "Escape closes the launcher")
js("actions.refresh()")

# --- overlay confirm dialog: Cancel focus, dialog name, Escape cancels --------
before = len(quickshell.commands)
check(js("actions.run('session.shutdown')") is True, "shutting down asks first")
check(wait(lambda: js("surfaces.current") == "confirm"), "the confirm surface opens")
confirm = panel("confirm")
check(wait(lambda: search(confirm, "item.objectName === 'confirm-panel'", "item.Accessible.role === Accessible.Dialog") is True),
      "the confirm panel is named as a dialog")
check(search(confirm, "item.objectName === 'confirm-panel'", "String(item.Accessible.name).indexOf('Shut down') === 0") is True,
      "its accessible name is the localized question")
check(wait(lambda: search(confirm, "item.activeFocus && item.Accessible.name === 'Cancel'", "true") is True),
      "Cancel has the initial focus")
key(Qt.Key.Key_Escape)
check(wait(lambda: js("surfaces.current") == "") and len(quickshell.commands) == before,
      "Escape cancels the confirm dialog without running the action")
shoot("a11y-confirm")

# --- Settings: focus rings, Escape, reset question focus return ----------------
check(js("settings.open('keyboard')") == "keyboard" and idle_settings(), "Settings opens at the keyboard page")
settings = window("Settings")
check(settings is not None, "the Settings window exists")
check(wait(lambda: search(settings, "item.objectName === 'settings-search' && item.border.width === 1", "true") is True),
      "the focused Settings search field shows a focus ring")
check(focus(settings, "item.objectName === 'keyboard.layout'"), "the button of a list can take the keyboard")
QTest.qWait(40)
check(wait(lambda: search(settings, "item.objectName === 'keyboard.layout' && item.border.width === 1", "true") is True),
      "the focused Settings button shows a focus ring")
js("settings.open('appearance')")
check(wait(lambda: search(settings, "item.objectName === 'appearance.accent' && item.cursorPosition !== undefined", "String(item.Accessible.name)") == "Accent color"),
      "a field to type in is called what its row is")
js("settings.open('keyboard')")
check(idle_settings(), "back at the keyboard page")
tom("settings", "set", "keyboard.layout", "de")
check(wait(lambda: js("settings.data.settings.find(s => s.key === 'keyboard.layout').value") == "de"),
      "a changed setting is re-read")
check(focus(settings, "item.objectName === 'keyboard.layout'"), "it can take the keyboard")
QTest.qWait(40)
js("settings.askReset()")
check(wait(lambda: js("settings.question !== null")), "the reset question opens")
QTest.qWait(80)
check(wait(lambda: search(settings, "item.activeFocus && item.Accessible.name === 'Cancel'", "true") is True),
      "Cancel has the focus in the reset question")
check(search(settings, "item.Accessible.role === Accessible.Dialog && String(item.Accessible.name).indexOf('Reset Keyboard?') === 0",
             "true") is True, "the reset question names itself as a dialog")
shoot("a11y-reset-question")
press(settings, Qt.Key.Key_Escape)
check(wait(lambda: js("settings.question") is None), "Escape cancels the reset question")
check(js("settings.active") is True, "without closing Settings")
check(wait(lambda: search(settings, "item.activeFocus && item.objectName === 'keyboard.layout'", "true") is True),
      "focus returns to the control that opened the question")
press(settings, Qt.Key.Key_Escape)
check(wait(lambda: not js("settings.active")) and wait(lambda: window("Settings") is None),
      "Escape closes Settings from a control")

# --- Help: focus ring and Escape close ----------------------------------------
check(js("help.open('start')") == "start", "Help opens at the start topic")
check(wait(lambda: window("Help") is not None), "the Help window opens")
helpw = window("Help")
check(wait(lambda: search(helpw, "item.objectName === 'help-search' && item.border.width === 1", "true") is True),
      "the focused Help search field shows a focus ring")
check(focus(helpw, "item.objectName === 'open-manual' && item.activeFocusOnTab === true"), "a Help sidebar row can take the keyboard")
QTest.qWait(40)
check(wait(lambda: search(helpw, "item.objectName === 'open-manual' && item.border.width === 1",
                          "true") is True), "the focused Help button shows a focus ring")
press(helpw, Qt.Key.Key_Escape)
check(wait(lambda: not js("help.active")) and wait(lambda: window("Help") is None),
      "Escape closes Help from a control")

# --- Install Software: search/sidebar focus rings and Escape close ------------
check(js("catalog.open('')") == "all", "Install Software opens")
check(wait(lambda: window("Install Software") is not None), "the Install Software window opens")
catalogw = window("Install Software")
check(wait(lambda: search(catalogw, "item.objectName === 'catalog-search' && item.border.width === 1", "true") is True),
      "the focused Install Software search field shows a focus ring")
check(wait(lambda: search(catalogw, "item.objectName === 'place-all'", "true") is True), "the sidebar has places")
check(focus(catalogw, "item.objectName === 'place-all'"), "a sidebar row can take the keyboard")
QTest.qWait(40)
check(wait(lambda: search(catalogw, "item.objectName === 'place-all' && item.border.width === 1", "true") is True),
      "the focused sidebar row shows a focus ring")
press(catalogw, Qt.Key.Key_Escape)
check(wait(lambda: not js("catalog.active")) and wait(lambda: window("Install Software") is None),
      "Escape closes Install Software from a sidebar row")

# --- Welcome: initial focus and Escape close -----------------------------------
check(js("welcome.open()") == "hello", "Welcome opens at the first step")
check(wait(lambda: window("Welcome to Tom") is not None), "the Welcome window opens")
wel = window("Welcome to Tom")
check(wait(lambda: search(wel, "item.objectName === 'welcome-next' && item.activeFocus", "true") is True),
      "Get started has the initial focus")
press(wel, Qt.Key.Key_Escape)
check(wait(lambda: not js("welcome.active")) and wait(lambda: window("Welcome to Tom") is None),
      "Escape closes Welcome from its footer button")

# --- shortcut sheet: focus ring on the card -----------------------------------
js("surfaces.toggle('shortcuts')")
check(wait(lambda: js("shortcuts.groups.length") > 0 and "tom-shortcuts" in names()), "the shortcut sheet opens")
sheet = panel("shortcuts")
check(wait(lambda: search(sheet, "item.objectName === 'shortcut-sheet-card' && item.border.width === 1", "true") is True),
      "the focused shortcut sheet shows a focus ring")
key(Qt.Key.Key_Escape)
check(wait(lambda: js("surfaces.current") == ""), "Escape closes the shortcut sheet")

# --- active-app menu: initial focus, Up/Down, Escape --------------------------
QTest.qWait(120)
bar = next(w for w in panels() if name(w) == "tom-bar")
QTest.mouseClick(bar, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, QPoint(70, 15))
QTest.qWait(100)
popup = next((w for w in panels() if name(w) == "popup"), None)
check(popup is not None, "the app menu opens")
if popup:
    check(wait(lambda: search(popup, "item.objectName === 'menu' && item.activeFocus", "item.entries[item.selected].title") == "New Window"),
          "the first app-menu entry has the initial focus")
    press(popup, Qt.Key.Key_Down)
    check(search(popup, "item.objectName === 'menu' && item.activeFocus", "item.entries[item.selected].title") == "Close Window",
          "Down moves through the app menu")
    press(popup, Qt.Key.Key_Up)
    check(search(popup, "item.objectName === 'menu' && item.activeFocus", "item.entries[item.selected].title") == "New Window",
          "Up moves back")
    shoot("a11y-app-menu")
    press(popup, Qt.Key.Key_Escape)
    check(wait(lambda: "popup" not in names()), "Escape closes the app menu")
    check(search(bar, "item.objectName === 'bar-app'", "!item.activeFocus && item.border.width === 0") is True,
          "a pointer-opened menu leaves no focus ring on its opener")

finish()
