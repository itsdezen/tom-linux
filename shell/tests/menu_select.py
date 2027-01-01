"""Choose from lists against stubs, with menu-select.qml; see harness.py.

Usage: menu_select.py <repository> <temporary directory> [<screenshot directory>]
"""

import json
import os
import sys
from pathlib import Path

os.environ["TOM_TEST_SHELL"] = "menu-select.qml"
TMP = Path(sys.argv[2]).resolve()
MULTIPLE = os.environ.get("TOM_TEST_MULTIPLE") == "1"
RESULT = TMP / "result"
CHANGE = TMP / "change"
# Refuses Korean, and says what is in effect.
CHANGE.write_text("""#!/usr/bin/env python3
import json, sys
wanted = json.loads(sys.argv[1])
if "Korean" in wanted: sys.exit(1)
print(json.dumps(wanted))
""")
CHANGE.chmod(0o755)
os.environ["TOM_MENU_SELECT_RESULT"] = str(RESULT)
os.environ["TOM_MENU_SELECT"] = json.dumps({
    "title": "Input methods", "multiple": MULTIPLE, "change": [str(CHANGE)] if MULTIPLE else [],
    "options": ["Vietnamese", "Japanese", "Korean"], "selected": ["Vietnamese"],
})

from PySide6.QtCore import Qt
from PySide6.QtTest import QTest

from harness import check, click, engine, finish, js, key, panels, search, shoot, wait

quits = []
engine.quit.connect(lambda: quits.append(True))
window = lambda: panels()[0]
chosen = lambda: list(js("chosen"))
row = lambda name: f"item.objectName === 'option={name}'"
answer = lambda: json.loads(RESULT.read_text())["chosen"] if RESULT.exists() else "none"

QTest.qWait(100)
shoot("menu-select-multiple" if MULTIPLE else "menu-select")
check(search(window(), "item.objectName === 'select-title'", "item.text") == "Input methods", "the title is shown")
check(search(window(), row("Vietnamese"), "item.current") is True, "what is chosen has a mark")
if MULTIPLE:
    click(window(), row("Japanese"))
    check(wait(lambda: chosen() == ["Vietnamese", "Japanese"]), "a click switches one on")
    check(search(window(), row("Japanese"), "item.current") is True, "and marks it")
    click(window(), row("Korean"))
    check(wait(lambda: not js("changing")) and chosen() == ["Vietnamese", "Japanese"], "a change that fails is taken back")
    click(window(), row("Vietnamese"))
    check(wait(lambda: chosen() == ["Japanese"]), "a click switches one off")
    check(answer() == "none", "the question stays open")
    click(window(), "item.objectName === 'select-accept'")
    check(wait(lambda: answer() == ["Japanese"]), "Done answers with the selection")
elif os.environ.get("TOM_TEST_CANCEL") == "1":
    key(Qt.Key.Key_Escape)
    check(wait(lambda: answer() is None), "Escape is no answer")
else:
    key(None, "jap")
    key(Qt.Key.Key_Return)
    check(wait(lambda: answer() == ["Japanese"]), "typing finds one, Enter answers")
check(len(quits) == 1, "and the window ends")
finish()
