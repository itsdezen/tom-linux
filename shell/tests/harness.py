"""Load the shell in a plain Qt engine with stubs for the Quickshell modules.

The scripts that import this take: <repository> <temporary directory>
[<screenshot directory>]. Importing it loads shell.qml.

Needs PySide6 (Qt 6.6 or newer). This proves that the QML loads, binds and
reacts; it does not prove anything about Quickshell, Wayland or Hyprland. The
stubs offer only members that exist in Quickshell's source.
"""

import json
import os
import subprocess
import sys
import time
from collections import Counter
from pathlib import Path

# Always run headless, even when the tests are started from a Wayland/X11
# desktop session with QT_QPA_PLATFORM set.
os.environ["QT_QPA_PLATFORM"] = "offscreen"
os.environ["QT_QUICK_BACKEND"] = "software"

from PySide6.QtCore import (Property, Q_ARG, QMetaObject, QObject, QPoint, QProcess, QProcessEnvironment, Qt, QTimer, QUrl,
                            Signal, Slot, qInstallMessageHandler)
from PySide6.QtGui import QColor, QGuiApplication
from PySide6.QtQml import (ListProperty, QJSValue, QmlAttached, QmlElement, QQmlComponent, QQmlEngine,
                           QQmlExpression, qmlContext, qmlRegisterSingletonInstance,
                           qmlRegisterSingletonType, qmlRegisterType)
from PySide6.QtQuick import QQuickWindow
from PySide6.QtTest import QTest
from shiboken6 import getCppPointer

REPO, TMP = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
SHOTS = Path(sys.argv[3]).resolve() if len(sys.argv) > 3 else None
HOME = TMP / "home"
# The welcome would open in every test. The one about it asks for it.
WELCOME = HOME / ".local/state/tom/welcome.json"
TOOLS = HOME / ".local/state/tom/welcome-tools.json"
if not WELCOME.exists() and not os.environ.get("TOM_TEST_WELCOME"):
    WELCOME.parent.mkdir(parents=True, exist_ok=True)
    WELCOME.write_text('{"state": "done"}\n')
if not TOOLS.exists() and not os.environ.get("TOM_TEST_WELCOME"):
    TOOLS.parent.mkdir(parents=True, exist_ok=True)
    TOOLS.write_text('{"version": 1, "state": "complete"}\n')
messages = []
layers = {}
failures = 0


class Quickshell(QObject):
    changed = Signal()
    screensChanged = Signal()

    def __init__(self):
        super().__init__()
        self.shown = [{"name": "one"}]
        self.commands = []
        self.clipboard = ""

    screens = Property("QVariantList", lambda self: self.shown, notify=screensChanged)

    def plug(self, *screens):
        """Replace the connected screens: dictionaries with name, width and height."""
        self.shown = list(screens)
        self.screensChanged.emit()

    shellDir = Property(str, lambda self: str(REPO / "shell"), constant=True)

    def set_clipboard(self, value):
        self.clipboard = value

    clipboardText = Property(str, lambda self: self.clipboard, set_clipboard, notify=changed)

    @Slot(str, result="QVariant")
    def env(self, name):
        return os.environ.get(name)

    @Slot(str, bool, result=str)
    def iconPath(self, name, check):
        # The Tom icon theme from the checkout, as Quickshell's icon lookup
        # would find it when the desktop theme selects Tom.
        path = REPO / "branding/icons/Tom/scalable/apps" / (name + ".svg")
        return "file://" + str(path) if path.is_file() else ""

    @Slot("QVariant")
    def execDetached(self, command):
        value = command.toVariant() if isinstance(command, QJSValue) else command
        self.commands.append(value["command"] if isinstance(value, dict) else value)


class FileViewBase(QObject):
    fileChanged = Signal()
    textChanged = Signal()
    pathChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.file, self.content = "", ""
        self.watching = False
        # Polling, so that the result does not depend on this system's watcher.
        self.timer = QTimer(self, interval=50)
        self.timer.timeout.connect(self.check)
        self.timer.start()

    # A QML file extends this type, which only declared slots survive.
    @Slot()
    def check(self):
        if self.watching and self.read() != self.content:
            self.fileChanged.emit()

    def read(self):
        try:
            return Path(self.file).read_text()
        except OSError:
            return ""

    def set_path(self, value):
        self.file = value
        self.pathChanged.emit()
        self.reload()

    path = Property(str, lambda self: self.file, set_path, notify=pathChanged)
    flag = lambda: Property(bool, lambda self: True, lambda self, value: None)
    blockLoading, watchChanges, atomicWrites, printErrors = flag(), flag(), flag(), flag()
    preload, blockAllReads, blockWrites = flag(), flag(), flag()
    loaded = Property(str, lambda self: self.content, notify=textChanged)

    @Slot()
    def reload(self):
        # Like Quickshell, watch nothing while the directory does not exist.
        self.watching = Path(self.file).parent.is_dir()
        self.content = self.read()
        self.textChanged.emit()

    @Slot(str)
    def setText(self, value):
        Path(self.file).write_text(value)


class StdioCollector(QObject):
    streamFinished = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.output = ""

    text = Property(str, lambda self: self.output, notify=streamFinished)


class SplitParser(QObject):
    read = Signal(str, arguments=["data"])
    markerChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.marker, self.rest = "\n", ""

    def set_marker(self, value):
        self.marker = value

    def feed(self, text):
        # Without a marker Quickshell passes output on as it comes.
        *lines, self.rest = (self.rest + text).split(self.marker) if self.marker else (text, "")
        for line in lines:
            self.read.emit(line)

    splitMarker = Property(str, lambda self: self.marker, set_marker, notify=markerChanged)


class Process(QObject):
    changed = Signal()
    exited = Signal(int, int)
    started = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.arguments, self.collector, self.problems, self.input = [], None, None, False
        self.pending, self.surroundings = False, {}
        # Not a child: Quickshell ends a process whose object is gone, while Qt
        # would complain that it still runs.
        self.process = process = QProcess(app)
        self.destroyed.connect(process.kill)
        self.process.finished.connect(self.finish)
        self.process.readyReadStandardOutput.connect(self.stream)
        app.aboutToQuit.connect(self.process.kill)

    # Slots for the same reason as in FileViewBase.
    @Slot()
    def stream(self):
        if isinstance(self.collector, SplitParser):
            self.collector.feed(bytes(self.process.readAllStandardOutput()).decode())

    @Slot(int, QProcess.ExitStatus)
    def finish(self, code, _status):
        for collector, output in ((self.collector, self.process.readAllStandardOutput()),
                                  (self.problems, self.process.readAllStandardError())):
            if isinstance(collector, StdioCollector):
                collector.output = bytes(output).decode()
                collector.streamFinished.emit()
        self.changed.emit()
        self.exited.emit(code, 0)

    def is_running(self):
        # Quickshell says so from the moment it is asked to.
        return self.pending or self.process.state() != QProcess.ProcessState.NotRunning

    def set_running(self, value):
        # Quickshell starts a process once its object is complete.
        if value and not self.is_running():
            self.pending = True
            QTimer.singleShot(0, self.start)
            self.changed.emit()
        elif not value and self.pending:
            self.pending = False
            self.changed.emit()
        elif not value and self.is_running():
            # Quickshell sends SIGTERM and reports the end later.
            self.process.terminate()

    @Slot()
    def start(self):
        if self.pending:
            self.pending = False
            self.process.start(self.arguments[0], self.arguments[1:])
            self.started.emit()
            if not self.input:
                self.process.closeWriteChannel()
            self.changed.emit()

    def set_command(self, value):
        self.arguments = list(value)

    def set_environment(self, value):
        self.surroundings = value.toVariant() if isinstance(value, QJSValue) else dict(value)
        environment = QProcessEnvironment.systemEnvironment()
        for name, text in self.surroundings.items():
            environment.insert(name, str(text))
        self.process.setProcessEnvironment(environment)

    def set_collector(self, value):
        self.collector = value

    def set_problems(self, value):
        self.problems = value

    @Slot(str)
    def write(self, value):
        self.process.write(value.encode())

    def set_input(self, value):
        self.input = value
        if not value and self.is_running():
            self.process.closeWriteChannel()

    stdinEnabled = Property(bool, lambda self: self.input, set_input, notify=changed)
    command = Property("QStringList", lambda self: self.arguments, set_command)
    running = Property(bool, is_running, set_running, notify=changed)
    environment = Property("QVariant", lambda self: self.surroundings, set_environment)
    stdout = Property(QObject, lambda self: self.collector, set_collector)
    stderr = Property(QObject, lambda self: self.problems, set_problems)


class IpcHandler(QObject):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.name = ""

    def set_target(self, value):
        self.name = value

    target = Property(str, lambda self: self.name, set_target)


QML_IMPORT_NAME, QML_IMPORT_MAJOR_VERSION = "Quickshell.Wayland", 1


class LayershellAttached(QObject):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.values = {}

    layer = Property(int, lambda self: self.values.get("layer", 2), lambda self, v: self.values.update(layer=v))
    keyboardFocus = Property(int, lambda self: self.values.get("keys", 0), lambda self, v: self.values.update(keys=v))
    namespace = Property(str, lambda self: self.values.get("name", ""), lambda self, v: self.values.update(name=v))


@QmlElement
@QmlAttached(LayershellAttached)
class WlrLayershell(QObject):
    @staticmethod
    def qmlAttachedProperties(_self, target):
        address = getCppPointer(target)[0]
        layers[address] = LayershellAttached(target)
        # A later window can get the same address.
        target.destroyed.connect(lambda: layers.pop(address, None))
        return layers[address]


def check(condition, label):
    global failures
    if not condition:
        failures += 1
    print(("ok - " if condition else "not ok - ") + label)


def wait(condition, seconds=10):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        QTest.qWait(20)
        if condition():
            return True
    return False


app = QGuiApplication([])
qInstallMessageHandler(lambda _kind, _context, text: messages.append(text))
# A crash in this script must not hide what QML complained about.
sys.excepthook = lambda *error: (sys.__excepthook__(*error), print("\n".join(messages)), print(names()))

quickshell = Quickshell()
qmlRegisterSingletonInstance(Quickshell, "Quickshell", 1, 0, "Quickshell", quickshell)
for kind in (FileViewBase, StdioCollector, SplitParser, Process, IpcHandler):
    qmlRegisterType(kind, "Quickshell.Io", 1, 0, kind.__name__)
for path in sorted((REPO / "shell/tests/stubs").glob("*/*.qml")):
    register = qmlRegisterSingletonType if path.read_text().startswith("pragma Singleton") else qmlRegisterType
    register(QUrl.fromLocalFile(str(path)), path.parent.name, 1, 0, path.stem)

engine = QQmlEngine()
# Shadow the installed Quickshell QML module with empty qmldirs for the stub
# modules registered above, so a system package whose native plugin is not
# loadable in a plain Qt engine cannot break the tests.
shadow = TMP / "qml-stubs"
for module in sorted({path.parent.name for path in (REPO / "shell/tests/stubs").glob("*/*.qml")}):
    directory = shadow.joinpath(*module.split("."))
    directory.mkdir(parents=True, exist_ok=True)
    (directory / "qmldir").write_text(f"module {module}\n")
engine.addImportPath(str(shadow))
component = QQmlComponent(engine, QUrl.fromLocalFile(str(REPO / "shell" / os.environ.get("TOM_TEST_SHELL", "shell.qml"))))
started = time.monotonic()
shell = component.create()
# How long that took, in seconds; see cost.py.
START = time.monotonic() - started
if shell is None:
    print("not ok - shell.qml loads\n" + component.errorString())
    sys.exit(1)


def js(code, scope=None):
    expression = QQmlExpression(qmlContext(shell), scope or shell, code)
    value = expression.evaluate()
    if expression.hasError():
        messages.append(expression.error().toString())
    value = value[0] if isinstance(value, tuple) else value
    return value.toVariant() if isinstance(value, QJSValue) else value


def panels():
    return [w for w in app.allWindows() if isinstance(w, QQuickWindow) and w.isVisible()]


def layer(window):
    return layers.get(getCppPointer(window)[0])


def name(window):
    return layer(window).namespace if layer(window) else window.objectName()


def names():
    return sorted(name(window) for window in panels())


def shoot(label):
    if SHOTS:
        QTest.qWait(300)
        for window in panels():
            window.grabWindow().save(str(SHOTS / f"{label}-{name(window)}.png"))


def search(window, condition, result):
    """Search a window's visible items in QML: Python wrappers can outlive an item."""
    return js("(function look(item) {"
              "  if (!item.visible) return null;"
              f"  if ({condition}) return {result};"
              "  for (var i = 0; i < item.children.length; i++) {"
              "    var found = look(item.children[i]); if (found !== null) return found"
              "  }"
              "  return null"
              "})(contentItem)", window)


def cut(window, condition="true"):
    """The texts in items that match `condition` that do not fit and end in dots."""
    return json.loads(js("JSON.stringify((function all(item, inside) {"
              "  if (!item.visible) return [];"
              f"  inside = inside || !!({condition});"
              "  var found = inside && item.truncated ? [item.text] : [];"
              "  for (var i = 0; i < item.children.length; i++) found = found.concat(all(item.children[i], inside));"
              "  return found"
              "})(contentItem, false))", window))


def contrast(window, condition):
    """The contrast (WCAG) of a text with the color most of what is behind it has."""
    text = search(window, condition, "JSON.stringify([item.mapToItem(null, (item.width - item.contentWidth) / 2, 0), "
                  "item.contentWidth, item.contentHeight, String(item.color)])")
    if text is None:
        return 0
    place, width, height, ink = json.loads(text)
    picture = window.grabWindow()
    ratio = picture.width() / window.width()
    # Windows are translucent over the themed desktop wallpaper; compose the
    # captured RGBA pixels over that background before measuring contrast.
    backdrop = QColor(str(js("String(theme.colors.background)")))

    def composed(x, y):
        color = picture.pixelColor(int(x * ratio), int(y * ratio))
        alpha = color.alphaF()
        if alpha >= 1.0:
            return color
        return QColor.fromRgbF(
            color.redF() * alpha + backdrop.redF() * (1 - alpha),
            color.greenF() * alpha + backdrop.greenF() * (1 - alpha),
            color.blueF() * alpha + backdrop.blueF() * (1 - alpha))

    behind = Counter(composed(x, y).rgb() for x in range(int(place["x"]) - 3, int(place["x"] + width) + 3)
                     for y in range(int(place["y"]), int(place["y"] + height)))

    def light(color):
        parts = [part / 12.92 if part <= 0.03928 else ((part + 0.055) / 1.055) ** 2.4
                 for part in (color.redF(), color.greenF(), color.blueF())]
        return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2] + 0.05

    one, other = light(QColor(ink)), light(QColor.fromRgb(behind.most_common(1)[0][0]))
    return max(one, other) / min(one, other)


def click(window, condition):
    """Click the first item that matches; False if there is none."""
    place = search(window, condition, "item.mapToItem(null, item.width / 2, item.height / 2)")
    if place is None:
        return False
    QTest.mouseClick(window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, place.toPoint())
    QTest.qWait(30)
    return True


def pick(window, name, query, value):
    """Open the list behind a button, type into it and take the first answer.

    Returns whether that answer was the option with this value."""
    if not click(window, f"item.objectName === {json.dumps(name)}"):
        return False
    if not wait(lambda: search(window, "item.objectName === 'option-search'", "true"), 5):
        return False
    window.requestActivate()
    wait(lambda: search(window, "item.objectName === 'option-search'", "item.border.width === 1"), 5)
    for letter in query:
        QTest.keyClick(window, letter)
    QTest.qWait(50)
    first = search(window, "item.objectName === 'option-list'", "item.found.length ? item.found[0].value : null")
    QTest.keyClick(window, Qt.Key.Key_Return)
    closed = wait(lambda: search(window, "item.objectName === 'option-list'", "true") is None, 5)
    return first == value and closed


def tom(*arguments):
    subprocess.run([str(REPO / "bin/tom"), *arguments], check=True, stdout=subprocess.DEVNULL)


def key(code, text=""):
    window = next(w for w in panels() if layer(w) and layer(w).keyboardFocus == 1)
    window.requestActivate()
    if text:
        for letter in text:
            QTest.keyClick(window, letter)
    else:
        QTest.keyClick(window, code)
    QTest.qWait(30)


def finish():
    complaints = [m for m in messages if not m.startswith(("Populating font family aliases", "OpenType support missing"))]
    check(not complaints, "no QML warnings")
    for text in sorted(set(complaints)):
        print("  # " + text)
    # Without taking everything apart: bindings that run while the singletons they
    # read are being destroyed can crash Qt, after all is checked.
    for process in app.findChildren(QProcess):
        process.kill()
        process.waitForFinished(1000)
    sys.stdout.flush()
    sys.stderr.flush()
    os._exit(1 if failures else 0)
