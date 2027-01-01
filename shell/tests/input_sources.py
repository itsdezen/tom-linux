"""Input Sources in Settings and the menu bar, against stubs.

Usage: input_sources.py <repository> <temporary directory> [<screenshot directory>]
"""

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from PySide6.QtCore import QPoint, Qt
from PySide6.QtTest import QTest

import harness
from harness import HOME, check, finish, js, name, names, panels, shoot, wait

CONFIG = HOME / ".config/tom"
PROFILE = HOME / ".config/fcitx5/profile"


def panel(surface):
    return next((w for w in panels() if name(w) == "tom-" + surface), None)


def window():
    return next((w for w in panels() if w.title() == "Settings"), None)


def search(condition, result):
    return harness.search(window(), condition, result)


def shows(text):
    return search(f"typeof item.text === 'string' && item.text.indexOf({json.dumps(text)}) >= 0", "true") is True


def press(name):
    condition = f"item.Accessible.name === {json.dumps(name)}"
    harness.search(window(), condition, "(function() { for (var up = item; up; up = up.parent) if (up.reveal) up.reveal(item) })()")
    QTest.qWait(50)
    return harness.click(window(), condition)


def wait_list():
    return wait(lambda: search("item.objectName === 'option-list'", "true"), 5)


js("settings.open('keyboard')")
check(wait(lambda: window() is not None), "Settings opens on the Keyboard page")
check(wait(lambda: shows("Input Sources")), "the Input Sources section is on the Keyboard page")
check(wait(lambda: js("inputSources.items.some(i => i.id === 'keyboard-us')")), "English (US) is a source")
check(wait(lambda: js("inputSources.engines.length > 0")), "the generic engine list is loaded")
check(shows("English (US)"), "and is listed by name")
shoot("input-sources-keyboard")

# --- add Vietnamese Telex from the generic engine list -------------------------
check(search("item.objectName === 'input-sources-add'", "(item.clicked(), true)") is not False, "Add Input Source opens")
check(wait_list(), "the engine list opens")
check(search("item.objectName === 'option-list'", "item.found.some(o => o.value === 'unikey' && o.label === 'Vietnamese (Telex)')") is True,
      "Vietnamese (Telex) is in the generic engine list")
check(harness.click(window(), "item.objectName === 'input-source=unikey'"), "it can be chosen")
check(wait(lambda: js("inputSources.items.some(i => i.id === 'unikey')")), "and appears as a source")
check(wait(lambda: PROFILE.exists() and "Name=unikey" in PROFILE.read_text()), "the Fcitx profile records it")
check("DefaultIM=keyboard-us" in PROFILE.read_text(), "without making it the active source")
check(wait(lambda: shows("Vietnamese (Telex)")), "Settings shows it")
shoot("input-sources-added")

# --- reorder and remove like a list --------------------------------------------
check(press("Move up Vietnamese (Telex)"), "an added source can move up")
check(wait(lambda: PROFILE.read_text().index("Name=unikey") < PROFILE.read_text().index("Name=keyboard-us")), "the profile follows the new order")
check(wait(lambda: js("inputSources.items[0].id === 'unikey'")), "the list shows the new order")
check(press("Move down Vietnamese (Telex)"), "and down again")
check(wait(lambda: PROFILE.read_text().index("Name=keyboard-us") < PROFILE.read_text().index("Name=unikey")), "back in place")
check(wait(lambda: js("inputSources.items[0].id === 'keyboard-us'")), "and the list follows")
check(press("Remove Vietnamese (Telex)"), "a source can be removed")
check(wait(lambda: js("inputSources.items.every(i => i.id !== 'unikey')")), "and disappears")
check(wait(lambda: "Name=unikey" not in PROFILE.read_text()), "from the profile")
check(wait(lambda: js("inputSources.items.length === 1")), "and from the list")

# --- add it back and use the menu bar menu --------------------------------------
js("inputSources.add('unikey')")
check(wait(lambda: js("inputSources.items.some(i => i.id === 'unikey')")), "added again for the menu bar")
bar = panel("bar")
layout = harness.search(bar, "item.objectName === 'bar-layout'", "item.mapToItem(null, item.width / 2, item.height / 2)").toPoint()
check(harness.search(bar, "item.objectName === 'bar-layout'", "item.glyph") == "keyboard", "the menu bar shows a keyboard icon for the keyboard")
QTest.mouseClick(bar, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, layout)
QTest.qWait(80)
menu = next((w for w in panels() if name(w) == "popup"), None)
check(menu is not None, "clicking opens the compact input-source menu")
entries = harness.search(menu, "item.objectName === 'menu'", "item.entries.map(e => e.title)") if menu else []
check(any("Vietnamese (Telex)" in (title or "") for title in entries) and any("English (US)" in (title or "") for title in entries),
      f"the menu lists the sources: {entries}")
harness.click(menu, "item.entry && item.entry.title === 'Vietnamese (Telex)'")
check(wait(lambda: js("inputSources.current") == "unikey"), "choosing Telex makes it current")
check(wait(lambda: "DefaultIM=unikey" in PROFILE.read_text()), "and saves it to the profile")
check(wait(lambda: harness.search(bar, "item.objectName === 'bar-layout'", "item.glyph") == "globe"), "the icon follows the active source")
shoot("input-sources-menu")

# right click toggles to the next source
QTest.mouseClick(bar, Qt.MouseButton.RightButton, Qt.KeyboardModifier.NoModifier, layout)
check(wait(lambda: js("inputSources.current") == "keyboard-us"), "right click switches to the next source")
check(wait(lambda: harness.search(bar, "item.objectName === 'bar-layout'", "item.glyph") == "keyboard"), "and the icon updates live")

# an outside profile edit also updates live
PROFILE.write_text("[Groups/0]\nName=Default\nDefault Layout=us\nDefaultIM=unikey\n\n[Groups/0/Items/0]\nName=keyboard-us\nLayout=\n\n[Groups/0/Items/1]\nName=unikey\nLayout=\n\n[GroupOrder]\n0=Default\n")
check(wait(lambda: "DefaultIM=unikey" in (js("inputSources.profileText") or "")), "the profile watcher sees the edit")
check(wait(lambda: js("inputSources.current") == "unikey"), "an edit of the profile appears live")

window().close()
QTest.qWait(50)

# --- helper profile contract: defaults to English (US), Telex is inactive ----
with tempfile.TemporaryDirectory() as isolated:
    root = Path(isolated)
    (root / "config/tom").mkdir(parents=True)
    (root / "config/tom/language.conf").write_text("language = en\nregion = vi-VN\n")
    env = {**os.environ, "HOME": isolated, "XDG_CONFIG_HOME": str(root / "config")}
    env.pop("TOM_VCONSOLE_CONF", None)
    subprocess.run([sys.executable, str(harness.REPO / "shell/services/input-sources.py"), "seed"],
                   env=env, check=True)
    profile = root / "config/fcitx5/profile"
    text = profile.read_text()
    check("Name=keyboard-us" in text and "Name=unikey" in text and "DefaultIM=keyboard-us" in text,
          "a seeded Vietnam profile adds Telex next to the inactive English (US) keyboard")
    check(text.index("[GroupOrder]") > text.index("Name=unikey"),
          "the Fcitx profile keeps GroupOrder at the end")
    (root / "config/tom/language.conf").write_text("language = en\nregion = en-US\n")
    profile.unlink()
    subprocess.run([sys.executable, str(harness.REPO / "shell/services/input-sources.py"), "seed"],
                   env=env, check=True)
    text = profile.read_text()
    check("Name=keyboard-us" in text and "Name=unikey" not in text,
          "other regions seed only the English (US) keyboard")
finish()
