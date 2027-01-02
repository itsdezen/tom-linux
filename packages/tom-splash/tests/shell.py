"""Drive the splash shell state with Quickshell stubs and a temporary run dir.

Usage: shell.py <repository> <temporary directory>

Proves the unlock prompt message clears when a systemd request is submitted
or unlocked elsewhere, returns on a wrong-password retry, keeps PIN prompts,
and still shows messages a boot hook writes to the message file. Needs
PySide6; no Wayland or Quickshell is used.
"""

import os
import shutil
import sys
import time
from pathlib import Path

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QUICK_BACKEND", "software")

from PySide6.QtCore import Property, QObject, QTimer, QUrl, Signal, Slot, qInstallMessageHandler
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import (QQmlComponent, QQmlEngine, QQmlExpression, QmlAttached, QmlElement,
                           qmlContext, qmlRegisterSingletonInstance, qmlRegisterType)
from PySide6.QtTest import QTest
from shiboken6 import getCppPointer

REPO = Path(sys.argv[1]).resolve()
TMP = Path(sys.argv[2]).resolve()
WORK = TMP / "splash-shell"
RUN = WORK / "run"
UI = WORK / "ui"
UI.mkdir(parents=True, exist_ok=True)
RUN.mkdir(parents=True, exist_ok=True)
for source in (REPO / "default/splash/ui").glob("*.qml"):
    shutil.copy2(source, UI / source.name)
shell_source = (UI / "shell.qml").read_text(encoding="utf-8")
anchor = 'readonly property string run: "/run/tom-splash"'
assert anchor in shell_source
(UI / "shell.qml").write_text(shell_source.replace(anchor, f'readonly property string run: "{RUN}"'),
                              encoding="utf-8")

messages = []
failures = 0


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


class Quickshell(QObject):
    screensChanged = Signal()
    screens = Property("QVariantList", lambda self: [], notify=screensChanged)

    @Slot(str, result="QVariant")
    def env(self, name):
        return os.environ.get(name)


class I3(QObject):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.commands = []

    @Slot(str)
    def dispatch(self, command):
        self.commands.append(command)


class FileView(QObject):
    fileChanged = Signal()
    loaded = Signal()
    pathChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.file, self.content, self.watching = "", "", False
        self.timer = QTimer(self, interval=25)
        self.timer.timeout.connect(self.check)
        self.timer.start()

    def read(self):
        try:
            return Path(self.file).read_text(encoding="utf-8")
        except OSError:
            return ""

    @Slot()
    def check(self):
        if self.watching and self.read() != self.content:
            self.fileChanged.emit()

    def set_path(self, value):
        self.file = value
        self.pathChanged.emit()
        QTimer.singleShot(0, self.reload)

    path = Property(str, lambda self: self.file, set_path, notify=pathChanged)
    flag = lambda: Property(bool, lambda self: True, lambda self, value: None)
    blockLoading, watchChanges, atomicWrites, printErrors = flag(), flag(), flag(), flag()
    preload, blockAllReads, blockWrites = flag(), flag(), flag()

    @Slot()
    def reload(self):
        self.watching = bool(self.file) and Path(self.file).parent.is_dir()
        self.content = self.read()
        self.loaded.emit()

    @Slot(result=str)
    def text(self):
        return self.content

    @Slot(str)
    def setText(self, value):
        Path(self.file).write_text(value, encoding="utf-8")


class SplitParser(QObject):
    read = Signal(str)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.marker = "\n"

    def set_marker(self, value):
        self.marker = value

    splitMarker = Property(str, lambda self: self.marker, set_marker)


class Process(QObject):
    changed = Signal()
    started = Signal()
    exited = Signal(int)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.arguments, self.collector, self.input, self.is_running = [], None, False, False

    def set_running(self, value):
        if value and not self.is_running:
            self.is_running = True
            self.changed.emit()
            QTimer.singleShot(0, self.start)
        elif not value and self.is_running:
            self.is_running = False
            self.changed.emit()

    @Slot()
    def start(self):
        if self.is_running:
            self.started.emit()

    def set_command(self, value):
        self.arguments = list(value)

    def set_collector(self, value):
        self.collector = value

    @Slot(str)
    def write(self, value):
        pass

    def set_input(self, value):
        self.input = bool(value)

    stdinEnabled = Property(bool, lambda self: self.input, set_input)
    command = Property("QStringList", lambda self: self.arguments, set_command)
    running = Property(bool, lambda self: self.is_running, set_running, notify=changed)
    stdout = Property(QObject, lambda self: self.collector, set_collector)


class IpcHandler(QObject):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.name = ""

    def set_target(self, value):
        self.name = value

    target = Property(str, lambda self: self.name, set_target)


QML_IMPORT_NAME, QML_IMPORT_MAJOR_VERSION = "Quickshell.Wayland", 1
layers = {}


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


app = QGuiApplication([])
qInstallMessageHandler(lambda _kind, _context, text: messages.append(text))
sys.excepthook = lambda *error: (sys.__excepthook__(*error), print("\n".join(messages)))

qmlRegisterSingletonInstance(Quickshell, "Quickshell", 1, 0, "Quickshell", Quickshell())
qmlRegisterSingletonInstance(I3, "Quickshell.I3", 1, 0, "I3", I3())
for kind in (FileView, SplitParser, Process, IpcHandler):
    qmlRegisterType(kind, "Quickshell.Io", 1, 0, kind.__name__)
stubs = REPO / "shell/tests/stubs"
local_stubs = WORK / "stubs/Quickshell"
local_stubs.mkdir(parents=True, exist_ok=True)
(local_stubs / "ShellRoot.qml").write_text(
    "import QtQuick\n"
    "QtObject {\n"
    "  default property list<QtObject> children\n"
    "  component ShellSettings: QtObject { property bool watchFiles: true }\n"
    "  property ShellSettings settings: ShellSettings {}\n"
    "}\n",
    encoding="utf-8")
for module, names in (
    ("Quickshell", ("ExclusionMode", "PanelAnchors", "PanelMargins", "PanelWindow", "Region",
                    "Scope", "Variants")),
    ("Quickshell.Wayland", ("WlrKeyboardFocus", "WlrLayer")),
):
    for name in names:
        qmlRegisterType(QUrl.fromLocalFile(str(stubs / module.replace(".", "/") / (name + ".qml"))),
                        module, 1, 0, name)
qmlRegisterType(QUrl.fromLocalFile(str(local_stubs / "ShellRoot.qml")), "Quickshell", 1, 0, "ShellRoot")

engine = QQmlEngine()
shadow = WORK / "qml-stubs"
for module in ("Quickshell", "Quickshell.Io", "Quickshell.I3", "Quickshell.Wayland"):
    directory = shadow.joinpath(*module.split("."))
    directory.mkdir(parents=True, exist_ok=True)
    (directory / "qmldir").write_text(f"module {module}\n")
engine.addImportPath(str(shadow))

component = QQmlComponent(engine, QUrl.fromLocalFile(str(UI / "shell.qml")))
shell = component.create()
if shell is None:
    print("not ok - splash shell.qml loads\n" + component.errorString())
    sys.exit(1)
check(True, "the splash shell loads with Quickshell stubs")


def js(code):
    expression = QQmlExpression(qmlContext(shell), shell, code)
    value = expression.evaluate()
    if expression.hasError():
        messages.append(expression.error().toString())
    value = value[0] if isinstance(value, tuple) else value
    return value.toVariant() if hasattr(value, "toVariant") else value


def write(name, text):
    path = RUN / name
    temporary = RUN / (name + ".new")
    temporary.write_text(text, encoding="utf-8")
    os.replace(temporary, path)


def request(identifier, kind, message):
    write("request", f"id={identifier}\nkind={kind}\nmessage={message}\n")


PASSPHRASE = "Enter the passphrase to unlock the disk"
PIN = "Enter the PIN to unlock the disk"

check(wait(lambda: js("root.phase") == "splash" and js("root.message") == ""),
      "the splash starts with no message")

# A systemd request shows its prompt, and submitting it clears the prompt for
# the progress/loader screen.
request(1, "systemd", PASSPHRASE)
check(wait(lambda: js("root.phase") == "password" and js("root.message") == PASSPHRASE),
      "a systemd passphrase request shows the unlock message")
js("root.password.append('hunter2')")
js("root.submit()")
QTest.qWait(50)
check(js("root.phase") == "progress" and js("root.message") == "",
      "submitting the systemd passphrase clears the message on the progress screen")
check((RUN / "answer").read_text(encoding="utf-8") == "id=1\npassword=hunter2\n",
      "the systemd answer still carries the request id and password")

# A wrong password comes back as a new systemd request id: the failure and
# prompt message return.
request(2, "systemd", PASSPHRASE)
check(wait(lambda: js("root.phase") == "password" and js("root.password.failed")
           and js("root.message") == PASSPHRASE),
      "a wrong-password retry restores failure and the unlock message")
js("root.password.append('1')")
check(js("root.password.failed") is False, "typing clears the failure state")

# A PIN request still uses the PIN text, and submitting it also clears it.
request(3, "systemd", "PIN")
check(wait(lambda: js("root.phase") == "password" and js("root.message") == PIN),
      "a systemd PIN request shows the PIN message")
js("root.password.append('1234')")
js("root.submit()")
QTest.qWait(50)
check(js("root.phase") == "progress" and js("root.message") == "",
      "submitting the PIN clears the message on the progress screen")

# A boot hook's message file still sets the message, including during progress.
write("message", "Restoring snapshot 2\n")
check(wait(lambda: js("root.message") == "Restoring snapshot 2"),
      "a boot-hook message file still sets the message")

# Another unlock agent opening a systemd volume moves straight to progress
# without leaving its prompt message up.
request(4, "systemd", PASSPHRASE)
check(wait(lambda: js("root.phase") == "password" and js("root.message") == PASSPHRASE),
      "a later systemd request shows its prompt again")
write("unlocked", "4\n")
check(wait(lambda: js("root.phase") == "progress" and js("root.message") == ""),
      "unlocking elsewhere clears the systemd prompt message")

if failures:
    if messages:
        print("\n".join(sorted(set(messages))))
    sys.exit(1)
print("ok - splash shell prompt messages clear on progress and recover on retry")
