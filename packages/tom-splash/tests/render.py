"""Render the splash QML headlessly with Quickshell stubs.

Usage: render.py <repository> <temporary directory> [<screenshot directory>]

Proves the QML loads, the mark is centred and sized around 120px, the field
and progress bar keep their layout, and the boot palette renders white on
black with readable states. Needs PySide6; no Wayland or Quickshell is used.
"""

import json
import os
import sys
import time
from pathlib import Path

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QUICK_BACKEND", "software")

from PySide6.QtCore import Property, QObject, QUrl, qInstallMessageHandler
from PySide6.QtGui import QColor, QGuiApplication
from PySide6.QtQml import (QQmlComponent, QQmlEngine, QQmlExpression, QmlAttached, QmlElement,
                           qmlContext, qmlRegisterSingletonInstance, qmlRegisterType)
from PySide6.QtQuick import QQuickWindow
from PySide6.QtTest import QTest
from shiboken6 import getCppPointer

REPO = Path(sys.argv[1]).resolve()
TMP = Path(sys.argv[2]).resolve()
SHOTS = Path(sys.argv[3]).resolve() if len(sys.argv) > 3 else None
WORK = TMP / "splash-render"
WORK.mkdir(parents=True, exist_ok=True)
messages = []
failures = 0
layers = {}


class Quickshell(QObject):
    @property
    def screens(self):
        return []


QML_IMPORT_NAME, QML_IMPORT_MAJOR_VERSION = "Quickshell.Wayland", 1


class LayershellAttached(QObject):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.values = {}

    layer = Property(int, lambda self: self.values.get("layer", 2),
                     lambda self, value: self.values.update(layer=value))
    keyboardFocus = Property(int, lambda self: self.values.get("keys", 0),
                             lambda self, value: self.values.update(keys=value))
    namespace = Property(str, lambda self: self.values.get("name", ""),
                         lambda self, value: self.values.update(name=value))


@QmlElement
@QmlAttached(LayershellAttached)
class WlrLayershell(QObject):
    @staticmethod
    def qmlAttachedProperties(_self, target):
        address = getCppPointer(target)[0]
        layers[address] = LayershellAttached(target)
        target.destroyed.connect(lambda: layers.pop(address, None))
        return layers[address]


def check(condition, label):
    global failures
    if not condition:
        failures += 1
    print(("ok - " if condition else "not ok - ") + label)


def wait(condition, seconds=5):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        QTest.qWait(20)
        if condition():
            return True
    return False


colors_file = {}
for line in (REPO / "packages/tom-splash/tom/colors").read_text(encoding="utf-8").splitlines():
    key, value = line.split("=", 1)
    colors_file[key] = value

app = QGuiApplication([])
qInstallMessageHandler(lambda _kind, _context, text: messages.append(text))
sys.excepthook = lambda *error: (sys.__excepthook__(*error), print("\n".join(messages)))

qmlRegisterSingletonInstance(Quickshell, "Quickshell", 1, 0, "Quickshell", Quickshell())
stubs = REPO / "shell/tests/stubs"
for module, names in (
    ("Quickshell", ("ExclusionMode", "PanelAnchors", "PanelMargins", "PanelWindow", "Region")),
    ("Quickshell.Wayland", ("WlrKeyboardFocus", "WlrLayer")),
):
    for name in names:
        qmlRegisterType(QUrl.fromLocalFile(str(stubs / module.replace(".", "/") / (name + ".qml"))),
                        module, 1, 0, name)
engine = QQmlEngine()
shadow = WORK / "qml-stubs"
for module in ("Quickshell", "Quickshell.Wayland"):
    directory = shadow.joinpath(*module.split("."))
    directory.mkdir(parents=True, exist_ok=True)
    (directory / "qmldir").write_text(f"module {module}\n")
engine.addImportPath(str(shadow))

ui = REPO / "default/splash/ui"
fake_component = QQmlComponent(engine)
fake_component.setData(f'''import QtQuick
import {json.dumps("file://" + str(ui))}
QtObject {{
  id: fake
  property var colors: ({json.dumps(colors_file)})
  property Password password: Password {{ editable: true }}
  property Layouts layouts: Layouts {{ layout: "dk,us"; variant: "," }}
  property string phase: "splash"
  property real progress: 0
  property var texts: ({{
    passphrase: "Enter the passphrase to unlock the disk",
    pin: "Enter the PIN to unlock the disk",
    again: "That did not work. Please try again.",
    capsLock: "Caps Lock is on"
  }})
  property string message: ""
  property bool capsLock: false
  property int submits: 0
  function submit() {{ submits++ }}
  function dismiss() {{}}
  function showPointer() {{}}
}}'''.encode(), QUrl.fromLocalFile(str(WORK / "FakeShell.qml")))
fake = fake_component.create()
check(fake is not None, "the splash shell fixture loads")
if fake is None:
    print(fake_component.errorString())
    sys.exit(1)

component = QQmlComponent(engine, QUrl.fromLocalFile(str(ui / "Splash.qml")))
splash = component.createWithInitialProperties({"shell": fake})
check(splash is not None, "Splash.qml loads with Quickshell stubs")
if splash is None:
    print(component.errorString())
    sys.exit(1)
if not wait(lambda: isinstance(splash, QQuickWindow) and splash.isVisible()):
    check(False, "the splash window is shown")
    sys.exit(1)


def js(code):
    expression = QQmlExpression(qmlContext(splash), splash, code)
    value = expression.evaluate()
    if expression.hasError():
        messages.append(expression.error().toString())
    value = value[0] if isinstance(value, tuple) else value
    return value.toVariant() if hasattr(value, "toVariant") else value


FIND = ("(function find(item, name) { if (item.objectName === name) return item; "
        "for (var i = 0; i < item.children.length; i++) { "
        "var found = find(item.children[i], name); if (found) return found } return null })")


def read(name, prop):
    return js(f'{FIND}(contentItem, {json.dumps(name)}).{prop}')


def box_geometry(name):
    return json.loads(js(f'''(() => {{
      const item = {FIND}(contentItem, {json.dumps(name)});
      const p = item.mapToItem(contentItem, 0, 0);
      return JSON.stringify({{x: p.x, y: p.y, width: item.width, height: item.height,
        radius: item.radius ?? 0, visible: item.visible,
        color: item.color ? String(item.color) : "",
        border: item.border ? String(item.border.color) : ""}})
    }})()'''))


logo_source = QUrl.fromLocalFile(str(REPO / "packages/tom-splash/tom/logo-accent.png")).toString()
js(f'''(() => {{ const logo = {FIND}(contentItem, "splash-logo");
  logo.source = {json.dumps(logo_source)}; return true }})()''')
check(wait(lambda: read("splash-logo", "status") == 1), "the generated mark loads")
QTest.qWait(100)

# Palette from the generated colors file.
check(colors_file["background"] == "#000000" and colors_file["foreground"] == "#ffffff"
      and colors_file["accent"] == "#ffffff", "the QML splash reads the black/white boot palette")
check(read("splash-logo", "color") in ("#ffffff", "#ffffffff"), "the mark is white")

# Splash phase: mark alone, centred, around 120px and never the wordmark ratio.
logo = box_geometry("splash-logo")
screen = {"width": splash.width(), "height": splash.height()}
check(abs(logo["width"] - 120) <= 1, f"the mark is about 120px wide ({logo['width']})")
check(1.18 <= logo["width"] / logo["height"] <= 1.25,
      f"the mark keeps its own 246x202 ratio, not a wordmark lockup ({logo['width']}/{logo['height']})")
center = json.loads(js(f'''(() => {{
  const logo = {FIND}(contentItem, "splash-logo");
  const p = logo.mapToItem(null, logo.width / 2, logo.height / 2);
  return JSON.stringify({{x: p.x, y: p.y}})
}})()'''))
check(abs(center["x"] - screen["width"] / 2) <= 1 and abs(center["y"] - screen["height"] / 2) <= 1,
      "the mark is centred on the screen")
check(not js('''(() => {
  let found = false;
  (function all(item) {
    if (!item.visible) return;
    if (item.text !== undefined && String(item.text).toLowerCase().includes("tom")) found = true;
    for (let i = 0; i < item.children.length; i++) all(item.children[i])
  })(contentItem);
  return found
})()'''), "no wordmark text is shown on the splash")
if SHOTS:
    SHOTS.mkdir(parents=True, exist_ok=True)
    splash.grabWindow().save(str(SHOTS / "splash-mark.png"))

# Unlock phase: field stays under the mark, lock and layout remain in place.
fake.setProperty("phase", "password")
check(wait(lambda: box_geometry("splash-field")["visible"]), "the unlock field appears")
field = box_geometry("splash-field")
check(abs(field["x"] + field["width"] / 2 - screen["width"] / 2) <= 1, "the field stays centred")
check(abs(field["y"] - (logo["y"] + logo["height"] + 40)) <= 0.5,
      "field.y stays 40px below the mark")
frame = box_geometry("splash-field-frame")
check(frame["border"] in ("#ffffff", "#ffffffff"), "the field border is white")
fill = QColor(frame["color"])
check(fill.red() == fill.green() == fill.blue() and 0 < fill.red() < 40,
      f"the field shade is neutral on black ({frame['color']})")
layout = box_geometry("splash-layout")
check(layout["visible"] and layout["x"] + layout["width"] <= screen["width"] - 30
      and layout["y"] + layout["height"] <= screen["height"] - 30, "the layout indicator is visible bottom-right")
if SHOTS:
    splash.grabWindow().save(str(SHOTS / "splash-password.png"))

# Locked/error state remains readable on black/white.
js("shell.password.failed = true")
js("shell.password.text = 'catnap'")
check(wait(lambda: read("splash-message", "visible")), "the wrong-password message appears")
failed_frame = box_geometry("splash-field-frame")
check(failed_frame["border"] in ("#e5776f", "#e5776fffff")
      and read("splash-message", "color") in ("#e5776f", "#e5776fffff"),
      "the error state keeps the red error color")
check(read("splash-field", "color") in ("#e5776f", "#e5776fffff"), "the lock, eye and field turn red on failure")
js("shell.password.failed = false")
js("shell.password.text = ''")

# Progress phase: 200x4 pill with radius 2, centred over where the field was.
fake.setProperty("phase", "progress")
fake.setProperty("progress", 0.5)
check(wait(lambda: box_geometry("splash-progress")["visible"]), "the progress bar appears")
bar = box_geometry("splash-progress")
bar_fill = box_geometry("splash-progress-fill")
check((bar["width"], bar["height"], bar["radius"]) == (200, 4, 2),
      f"the loader is a 200x4 bar with radius height/2 ({bar['width']}x{bar['height']} r{bar['radius']})")
check(abs(bar["x"] + bar["width"] / 2 - screen["width"] / 2) <= 1, "the loader is centred")
check(abs(bar["y"] + bar["height"] / 2 - (field["y"] + field["height"] / 2)) <= 0.5,
      "the loader is vertically centred where the field was")
check((bar_fill["height"], bar_fill["radius"]) == (4, 2), "the fill has rounded ends too")
check(abs(bar_fill["width"] - 100) <= 1, f"the fill follows progress ({bar_fill['width']})")
check(bar_fill["color"] in ("#ffffff", "#ffffffff"), "the fill is white")
track = QColor(bar["color"])
check(track.red() == track.green() == track.blue() and 0 < track.red() < 80,
      f"the track is neutral dark grey ({bar['color']})")

# Screenshots and pixel checks: actual white pixels on a black screen.
QTest.qWait(150)
picture = splash.grabWindow()
corner = picture.pixelColor(0, 0)
check(corner.red() < 5 and corner.green() < 5 and corner.blue() < 5,
      f"the screen background renders black ({corner.name()})")
white = blue = 0
for y in range(picture.height()):
    for x in range(picture.width()):
        color = picture.pixelColor(x, y)
        if color.red() > 240 and color.green() > 240 and color.blue() > 240:
            white += 1
        elif color.blue() > color.red() + 40:
            blue += 1
check(white > 500, f"the white loader renders ({white} white pixels)")
check(blue == 0, f"no theme blue leaks into the boot splash ({blue} blue pixels)")

if SHOTS:
    splash.grabWindow().save(str(SHOTS / "splash-progress.png"))
    fake.setProperty("phase", "password")
    js("shell.password.failed = true")
    js("shell.password.text = 'catnap'")
    QTest.qWait(100)
    splash.grabWindow().save(str(SHOTS / "splash-password-error.png"))

if failures:
    if messages:
        print("\n".join(sorted(set(messages))))
    sys.exit(1)
print("ok - splash QML renders the neutral mark and loader")
