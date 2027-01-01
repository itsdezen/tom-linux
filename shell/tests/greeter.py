"""Log in against stubs with a stand-in for greetd; see harness.py.

Usage: greeter.py <repository> <temporary directory> [<screenshot directory>]
"""

import os

os.environ["TOM_TEST_SHELL"] = "greeter.qml"

from PySide6.QtCore import Qt, QUrl
from PySide6.QtQml import QQmlComponent
from PySide6.QtTest import QTest

from harness import check, click, engine, finish, js, key, panels, quickshell, search, shoot, wait

component = QQmlComponent(engine)
component.setData(b"import QtQuick; import Quickshell.Services.Greetd; QtObject { readonly property var greetd: Greetd }", QUrl())
probe = component.create()
greetd = lambda what: js("greetd." + what, probe)
window = lambda: panels()[0]
text = lambda name: search(window(), f"item.objectName === '{name}'", "item.text")


def enter(password):
    wait(lambda: js("lock.ready"))
    key(None, password)
    key(Qt.Key.Key_Return)


check(wait(lambda: js("lock.people.length") == 2), "people are listed, services are not")
check(js("lock.userName") == "Ada Lovelace", "the first one is asked")
QTest.qWait(100)
shoot("greeter")
enter("wrong")
check(wait(lambda: js("lock.failures") == 1), "a wrong password is refused")
check(text("lock-hint") == "Incorrect password." and text("lock-password") == "", "which is said")
check(greetd("launched_command") is None, "and starts nothing")
enter("wrong again")
check(wait(lambda: js("lock.failures") == 2) and greetd("asked") == ["ada", "ada"], "trying again asks greetd anew")
click(window(), "item.objectName === 'person-bob'")
for typed in ("denied", "twice"):
    enter(typed)
    check(wait(lambda: text("lock-hint") == "Incorrect password."), f"{typed}: a wrong password is called that however greetd reports it")
click(window(), "item.objectName === 'person-ada'")
click(window(), "item.objectName === 'person-bob'")
check(js("lock.user") == "bob" and js("lock.failures") == 0, "another person can be chosen")
check(search(window(), "item.objectName === 'lock-password'", "item.activeFocus"), "and types at once")
enter("broken")
check(wait(lambda: "could not be checked" in text("lock-hint")), "an error is not a wrong password")
enter("code")
check(wait(lambda: text("lock-hint") == "Code: "), "a further question is shown")
enter("42")
check(wait(lambda: greetd("launched_command") is not None), "its answer logs in")
check(greetd("launched_command") == ["/usr/share/tom/config/hypr/greeter-session.sh"] and greetd("asked")[-1] == "bob", "and starts the desktop through uwsm")
click(window(), "item.objectName === 'greeter-poweroff'")
check(quickshell.commands[-1] == ["systemctl", "poweroff"], "the computer can be turned off")
finish()
