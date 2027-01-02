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


def badge():
    shape = harness.search(bar, "item.objectName === 'input-source-badge-shape'",
                           "JSON.stringify([item.border.width, String(item.color), String(item.border.color)])")
    caption = harness.search(bar, "item.objectName === 'input-source-badge-text'",
                             "JSON.stringify([item.text, String(item.color)])")
    return json.loads(shape), json.loads(caption)


def badge_state():
    layout_item = harness.search(bar, "item.objectName === 'bar-layout'",
                                 "JSON.stringify([item.short, item.filled, item.Accessible.name])")
    shape, caption = badge()
    return json.loads(layout_item), shape, caption


BADGE_GEOMETRY = """(function() {
  var badge = item, shape = null, label = null
  ;(function walk(part) {
    if (part.objectName === "input-source-badge-shape") shape = part
    if (part.objectName === "input-source-badge-text") label = part
    for (var i = 0; i < part.children.length; i++) walk(part.children[i])
  })(badge)
  function box(part) { var at = part.mapToItem(null, 0, 0); return [at.x, at.y, part.width, part.height] }
  var button = badge.parent
  return JSON.stringify({
    badge: box(badge), shape: box(shape), radius: shape.radius, stroke: shape.border.width,
    label: box(label), font: [label.font.pixelSize, label.font.bold],
    buttonCenterY: button.mapToItem(null, 0, button.height / 2).y
  })
})()"""


def badge_geometry():
    return json.loads(harness.search(bar, "item.objectName === 'input-source-badge'", BADGE_GEOMETRY))


def check_badge_geometry(short, filled, geometry, reference=None):
    badge, shape, label = geometry["badge"], geometry["shape"], geometry["label"]
    cx, cy = badge[0] + badge[2] / 2, badge[1] + badge[3] / 2
    shape_cx, shape_cy = shape[0] + shape[2] / 2, shape[1] + shape[3] / 2
    left, right = label[0] - badge[0], badge[0] + badge[2] - (label[0] + label[2])
    check(abs(shape[0] - badge[0]) < 0.5 and abs(shape[1] - badge[1]) < 0.5 and abs(shape[2] - badge[2]) < 0.5 and abs(shape[3] - badge[3]) < 0.5,
          f"{short}: the badge shape fills its box: {badge} {shape}")
    check(abs(shape_cx - cx) < 0.5 and abs(shape_cy - cy) < 0.5, f"{short}: the shape is centered: {badge} {shape}")
    check(abs(label[0] + label[2] / 2 - cx) < 0.75 and abs(label[1] + label[3] / 2 - cy) < 0.75,
          f"{short}: the letters are optically centered: {label} in {badge}")
    check(abs(left - right) < 0.75 and left >= 4, f"{short}: the side padding is symmetric: {left} {right}")
    check(abs(geometry["buttonCenterY"] - cy) < 0.5, f"{short}: the badge shares the bar's vertical center")
    if filled:
        check(abs(badge[2] - badge[3]) < 0.5, f"{short}: a filled one-letter badge is a square: {badge}")
    else:
        check(badge[2] > badge[3] + 2, f"{short}: a two-letter outlined badge is a rectangle: {badge}")
    if reference is not None:
        check(abs(badge[3] - reference["badge"][3]) < 0.01 and abs(cy - (reference["badge"][1] + reference["badge"][3] / 2)) < 0.01,
              f"{short}: both badges have the same height and vertical alignment")
        check(abs(geometry["radius"] - reference["radius"]) < 0.01 and geometry["font"] == reference["font"] and geometry["font"][1] is True,
              f"{short}: both badges share corners and font weight")


def check_badge(short, filled):
    layout_item, shape, caption = badge_state()
    foreground = js("String(theme.colors.foreground)")
    background = js("String(theme.colors.background)")
    ok = (layout_item[0] == short and layout_item[1] is filled and caption[0] == short)
    if filled:
        ok = ok and shape[0] == 0 and shape[1] == foreground and caption[1] == background
    else:
        ok = ok and abs(shape[0] - 1.5) < 0.01 and shape[1] in ("#00000000", "transparent") and shape[2] == foreground and caption[1] == foreground
    check(ok, f"the {short} badge has the right filled/outline shape and colors: {layout_item} {shape} {caption}")
    return ok


check(harness.search(bar, "item.objectName === 'bar-input-source'", "true") is True,
      "the input source keeps its wrapper name")
layout = harness.search(bar, "item.objectName === 'bar-layout'", "item.mapToItem(null, item.width / 2, item.height / 2)").toPoint()


def input_focus():
    return json.loads(harness.search(bar, "item.objectName === 'bar-layout'",
                                     "JSON.stringify([item.activeFocus, item.border.width])"))


check_badge("A", True)
glyph_y = harness.search(bar, "item.paths !== undefined && String(item.name).indexOf('battery-') === 0",
                        "item.mapToItem(null, 0, item.height / 2).y")
a_geometry = badge_geometry()
check_badge_geometry("A", True, a_geometry)
check(glyph_y is not None and abs((a_geometry["badge"][1] + a_geometry["badge"][3] / 2) - glyph_y) < 1,
      f"the badge lines up with the other bar glyphs: {a_geometry['badge']} {glyph_y}")
shoot("input-source-badge-A")
check("English (US)" in (harness.search(bar, "item.objectName === 'bar-layout'", "String(item.Accessible.name)") or ""),
      "the badge keeps the full accessible source name")
QTest.mouseClick(bar, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, layout)
QTest.qWait(80)
menu = next((w for w in panels() if name(w) == "popup"), None)
check(menu is not None, "clicking opens the compact input-source menu")
entries = harness.search(menu, "item.objectName === 'menu'", "item.entries.map(e => e.title)") if menu else []
check(any("Vietnamese (Telex)" in (title or "") for title in entries) and any("English (US)" in (title or "") for title in entries),
      f"the menu lists the sources: {entries}")
harness.click(menu, "item.entry && item.entry.title === 'English (US)'")
QTest.qWait(100)
check(js("inputSources.current") == "keyboard-us", "choosing the already checked source does nothing")
check(wait(lambda: "popup" not in names()) and input_focus() == [False, 0],
      f"a pointer-opened input menu leaves no focus ring on its opener: {input_focus()}")
QTest.mouseClick(bar, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, layout)
QTest.qWait(80)
menu = next((w for w in panels() if name(w) == "popup"), None)
harness.click(menu, "item.entry && item.entry.title === 'Vietnamese (Telex)'")
check(wait(lambda: js("inputSources.current") == "unikey"), "choosing Telex makes it current")
check(wait(lambda: badge_state()[0][0] == "VI"), "the icon follows the active source")
check_badge("VI", False)
vi_geometry = badge_geometry()
check_badge_geometry("VI", False, vi_geometry, a_geometry)
check(wait(lambda: "popup" not in names()) and input_focus() == [False, 0],
      f"choosing from the pointer-opened menu leaves no ring on the badge: {input_focus()}")
shoot("input-source-badge-VI")
shoot("input-sources-menu")

# keyboard opens the menu and gets the focus ring back afterwards
bar.requestActivate()
check(wait(lambda: bar.isActive()), "the bar can take the keyboard")
check(harness.search(bar, "item.objectName === 'bar-layout'", "(item.forceActiveFocus(), item.activeFocus)") is True,
      "the input source can take the keyboard")
QTest.qWait(40)
check(input_focus() == [True, 1], f"a keyboard-focused input source shows its ring: {input_focus()}")
QTest.keyClick(bar, Qt.Key.Key_Return)
QTest.qWait(80)
menu = next((w for w in panels() if name(w) == "popup"), None)
check(menu is not None, "Return opens the input-source menu from the keyboard")
if menu:
    QTest.keyClick(menu, Qt.Key.Key_Escape)
    QTest.qWait(100)
check(wait(lambda: "popup" not in names()), "Escape closes the keyboard-opened menu")
# The compositor hands the keyboard back to the bar after the popup closes.
bar.requestActivate()
check(wait(lambda: bar.isActive()), "the bar takes the keyboard again")
check(wait(lambda: input_focus() == [True, 1]), f"focus returns to the input source with its ring: {input_focus()}")
harness.search(bar, "item.objectName === 'bar-layout'", "(item.focus = false, true)")

# right click toggles to the next source
QTest.mouseClick(bar, Qt.MouseButton.RightButton, Qt.KeyboardModifier.NoModifier, layout)
check(wait(lambda: js("inputSources.current") == "keyboard-us"), "right click switches to the next source")
check(wait(lambda: badge_state()[0][0] == "A"), "and the icon updates live")
check_badge("A", True)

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


# --- helper contract with a live Fcitx stand-in --------------------------------
import importlib.util
spec = importlib.util.spec_from_file_location("tom_input_sources", harness.REPO / "shell/services/input-sources.py")
helper_module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helper_module)
for name, kind, engine, expected in (
    ("keyboard-us", "keyboard", {}, "A"), ("keyboard-latam", "keyboard", {}, "ES"),
    ("keyboard-de", "keyboard", {}, "DE"), ("keyboard-fr", "keyboard", {}, "FR"),
    ("keyboard-gb", "keyboard", {}, "GB"), ("unikey", "engine", {"short": "VI"}, "VI"),
    ("mozc", "engine", {"short": "JA"}, "JA"), ("hangul", "engine", {"short": "KO"}, "KO"),
    ("pinyin", "engine", {"short": "PY"}, "PY"), ("chewing", "engine", {"short": "ZY"}, "ZY"),
    ("cangjie5", "engine", {"short": "CJ"}, "CJ"), ("unknown", "engine", {}, "UN"),
):
    check(helper_module.badge_for(name, kind, engine) == expected, f"badge {name} -> {expected}")
check(helper_module.badge_for("keyboard-us", "keyboard") == "A" and helper_module.badge_for("unikey", "engine", {"short": "VI"}) == "VI",
      "keyboard layouts are filled and engines outlined through their item data")


def profile_text(items, default):
    text = "[Groups/0]\nName=Default\nDefault Layout=us\n" + f"DefaultIM={default}\n\n"
    for index, name in enumerate(items):
        text += f"[Groups/0/Items/{index}]\nName={name}\nLayout=\n\n"
    return text + "[GroupOrder]\n0=Default\n"


HELPER = str(harness.REPO / "shell/services/input-sources.py")
with tempfile.TemporaryDirectory() as live:
    root = Path(live)
    bin_dir = root / "bin"
    bin_dir.mkdir()
    config = root / "config"
    (config / "fcitx5").mkdir(parents=True)
    profile = config / "fcitx5/profile"
    state_path = root / "fcitx.json"
    log_path = root / "fcitx.log"
    bus_state = root / "bus.json"
    bus_log = root / "bus.log"
    (bin_dir / "fcitx5-remote").write_text(r"""#!/usr/bin/env python3
import json, os, sys, time
path = os.environ["FCITX_STUB"]
state = json.load(open(path))
arg = sys.argv[1] if len(sys.argv) > 1 else ""
with open(os.environ["FCITX_LOG"], "a") as log:
    log.write(" ".join([arg] + sys.argv[2:]).strip() + "\n")
if arg == "--check":
    sys.exit(0 if state.get("running", True) else 1)
if arg == "-n":
    print(state.get("current", ""))
    sys.exit(0)
if arg == "-s":
    if state.get("delay"):
        time.sleep(float(state["delay"]))
    if not state.get("noop"):
        state["current"] = sys.argv[2]
        json.dump(state, open(path, "w"))
    sys.exit(0)
print(state.get("state", "0"))
""")
    (bin_dir / "busctl").write_text(r"""#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
with open(os.environ["BUS_LOG"], "a") as log:
    log.write(" ".join(args) + "\n")
if os.environ.get("BUS_FAIL") == "1":
    sys.exit(1)
if "SetInputMethodGroupInfo" in args:
    values = args[args.index("ssa(ss)") + 1:]
    count = int(values[2])
    items = [[values[3 + 2 * i], values[4 + 2 * i]] for i in range(count)]
    json.dump({"group": values[0], "layout": values[1], "items": items}, open(os.environ["BUS_STATE"], "w"))
elif "Save" in args:
    info = json.load(open(os.environ["BUS_STATE"]))
    text = f"[Groups/0]\nName={info['group']}\nDefault Layout={info['layout']}\nDefaultIM=keyboard-us\n\n"
    for index, (name, layout) in enumerate(info["items"]):
        text += f"[Groups/0/Items/{index}]\nName={name}\nLayout={layout}\n\n"
    open(os.environ["FCITX_PROFILE_STUB"], "w").write(text + "[GroupOrder]\n0=Default\n")
""")
    (bin_dir / "hyprctl").write_text(r"""#!/bin/sh
printf '%s\n' "$*" >>"$HYPR_LOG"
exit 0
""")
    for script in ("fcitx5-remote", "busctl", "hyprctl"):
        (bin_dir / script).chmod(0o755)
    env = {**os.environ, "HOME": str(root), "XDG_CONFIG_HOME": str(config),
           "TOM_PATH": str(harness.REPO), "TOM_INPUT_LIVE": "1",
           "TOM_VCONSOLE_CONF": str(root / "vconsole.conf"),
           "FCITX_STUB": str(state_path), "FCITX_LOG": str(log_path),
           "BUS_STATE": str(bus_state), "BUS_LOG": str(bus_log),
           "FCITX_PROFILE_STUB": str(profile), "HYPR_LOG": str(root / "hypr.log"),
           "PATH": str(bin_dir) + ":" + os.environ.get("PATH", "")}
    env.pop("XDG_RUNTIME_DIR", None)

    def state(**values):
        current = {"running": True, "state": "0", "current": ""}
        current.update(values)
        state_path.write_text(json.dumps(current))

    def call(*arguments, timeout=8):
        return subprocess.run([sys.executable, HELPER, *arguments], env=env, capture_output=True, text=True, timeout=timeout)

    profile.write_text(profile_text(["keyboard-us", "unikey", "mozc"], "unikey"))
    state(running=True, state="0", current="")
    listed = json.loads(call("list").stdout)
    check(listed["running"] is True and listed["current"] == "",
          "state 0 with a blank -n is running, and DefaultIM does not become current")
    check([(item["id"], item["short"], item["filled"]) for item in listed["items"]]
          == [("keyboard-us", "A", True), ("unikey", "VI", False), ("mozc", "JA", False)],
          f"generic source badges come from the helper: {listed['items']}")

    before = profile.read_text()
    state(running=True, state="0", current="")
    result = call("next")
    check(result.returncode == 0 and json.loads(state_path.read_text())["current"] == "keyboard-us",
          f"a blank -n switches to the first source, not DefaultIM: {result.stderr}")
    check(profile.read_text() == before, "switching while Fcitx runs never rewrites the profile")
    state(running=True, state="0", current="keyboard-us")
    result = call("activate", "unikey")
    check(result.returncode == 0 and json.loads(state_path.read_text())["current"] == "unikey",
          f"activate asks Fcitx -s and waits for -n: {result.stderr}")
    check(profile.read_text() == before, "activate while Fcitx runs leaves DefaultIM alone")
    result = call("next")
    check(result.returncode == 0 and json.loads(state_path.read_text())["current"] == "mozc",
          "next cycles through three sources")
    result = call("next")
    check(result.returncode == 0 and json.loads(state_path.read_text())["current"] == "keyboard-us",
          "next wraps around the sources")

    state(running=True, state="0", current="keyboard-us", noop=True)
    before = profile.read_text()
    result = call("activate", "unikey")
    check(result.returncode != 0 and "did not switch" in result.stderr,
          f"a no-op -s at state 0 is reported as a failed switch: {result.stderr}")
    check(json.loads(state_path.read_text())["current"] == "keyboard-us" and profile.read_text() == before,
          "and changes neither the live source nor DefaultIM")
    check(call("activate", "no-such-source").returncode != 0, "an unknown source is refused")

    state(running=False, state="0", current="")
    profile.write_text(profile_text(["keyboard-us", "unikey"], "unikey"))
    result = call("activate", "keyboard-us")
    check(result.returncode == 0 and "DefaultIM=keyboard-us" in profile.read_text(),
          "without a running daemon the profile is the offline store")
    state(running=False, state="", current="")
    listed = json.loads(call("list").stdout)
    check(listed["running"] is False and listed["current"] == "keyboard-us",
          "offline listings follow the profile DefaultIM")

    # Profile edits while Fcitx runs go through live_set and Fcitx's Save.
    state(running=True, state="0", current="keyboard-us")
    profile.write_text(profile_text(["keyboard-us", "unikey"], "keyboard-us"))
    bus_log.write_text("")
    result = call("add", "mozc")
    check(result.returncode == 0 and "Name=mozc" in profile.read_text()
          and "SetInputMethodGroupInfo" in bus_log.read_text() and "Save" in bus_log.read_text(),
          f"add while running uses live_set and lets Fcitx save the profile: {result.stderr}")
    check(json.loads(call("list").stdout)["current"] == "keyboard-us",
          "adding a source does not change the live current source")
    result = call("move", "mozc", "up")
    check(result.returncode == 0 and profile.read_text().index("Name=mozc") < profile.read_text().index("Name=unikey"),
          f"move while running goes through live_set: {result.stderr}")
    result = call("remove", "mozc")
    check(result.returncode == 0 and "Name=mozc" not in profile.read_text(),
          f"remove while running goes through live_set: {result.stderr}")
    before = profile.read_text()
    env["BUS_FAIL"] = "1"
    result = call("add", "mozc")
    env.pop("BUS_FAIL")
    check(result.returncode != 0 and profile.read_text() == before,
          "a failed live edit does not write the profile directly")

    # Concurrent hotkey and bar invocations advance once each.
    state(running=True, state="0", current="keyboard-us", delay=0.15)
    profile.write_text(profile_text(["keyboard-us", "unikey", "mozc"], "keyboard-us"))
    first = subprocess.Popen([sys.executable, HELPER, "next"], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    second = subprocess.Popen([sys.executable, HELPER, "next"], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    first.communicate(timeout=8)
    second.communicate(timeout=8)
    check(first.returncode == 0 and second.returncode == 0
          and json.loads(state_path.read_text())["current"] == "mozc",
          "flock serializes concurrent next calls so both advance")

    # The Hyprland wrapper uses the helper when Fcitx has sources, otherwise hyprctl.
    wrapper = str(harness.REPO / "config/hypr/input-source.sh")
    state(running=True, state="0", current="keyboard-us")
    profile.write_text(profile_text(["keyboard-us", "unikey"], "keyboard-us"))
    (root / "hypr.log").write_text("")
    result = subprocess.run(["bash", wrapper], env=env, capture_output=True, text=True, timeout=8)
    check(result.returncode == 0 and json.loads(state_path.read_text())["current"] == "unikey"
          and "switchxkblayout" not in (root / "hypr.log").read_text(),
          f"the Ctrl+Space wrapper asks the helper when Fcitx has multiple sources: {result.stderr}")
    state(running=True, state="0", current="keyboard-us")
    profile.write_text(profile_text(["keyboard-us"], "keyboard-us"))
    (root / "hypr.log").write_text("")
    result = subprocess.run(["bash", wrapper], env=env, capture_output=True, text=True, timeout=8)
    check(result.returncode == 0 and "switchxkblayout all next" in (root / "hypr.log").read_text(),
          "with one source the wrapper switches the keyboard layout")
    state(running=False, state="", current="")
    (root / "hypr.log").write_text("")
    result = subprocess.run(["bash", wrapper], env=env, capture_output=True, text=True, timeout=8)
    check(result.returncode == 0 and "switchxkblayout all next" in (root / "hypr.log").read_text(),
          "without Fcitx the wrapper switches the keyboard layout")

    # configure.py adds ShareInputState=All to existing configs, preserving explicit values.
    config_home = root / "configure"
    (config_home / "fcitx5").mkdir(parents=True)
    user_config = config_home / "fcitx5/config"
    user_config.write_text("[Hotkey/TriggerKeys]\n0=F9\n\n[Behavior]\nActiveByDefault=True\n")
    subprocess.run([sys.executable, "-c", "import sys; sys.path.insert(0, sys.argv[1]); import configure; configure.defaults(__import__('pathlib').Path(sys.argv[2]))",
                    str(harness.REPO / "default/input-methods"), str(config_home)],
                   env={**env, "TOM_PATH": str(harness.REPO)}, check=True)
    updated = user_config.read_text()
    check("ShareInputState=All" in updated and "ActiveByDefault=True" in updated and "0=F9" in updated,
          "configure.py adds ShareInputState=All to an existing config")
    user_config.write_text("[Behavior]\nShareInputState=None\nActiveByDefault=True\n")
    subprocess.run([sys.executable, "-c", "import sys; sys.path.insert(0, sys.argv[1]); import configure; configure.defaults(__import__('pathlib').Path(sys.argv[2]))",
                    str(harness.REPO / "default/input-methods"), str(config_home)],
                   env={**env, "TOM_PATH": str(harness.REPO)}, check=True)
    check(user_config.read_text().count("ShareInputState=") == 1 and "ShareInputState=None" in user_config.read_text(),
          "configure.py preserves an explicit ShareInputState")
finish()
