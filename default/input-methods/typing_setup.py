"""Choose the active input methods of Fcitx (`tom keyboard input-methods`).

Keyboard layouts belong to Settings (`keyboard.layout`), not to this."""

from collections import Counter
import json
import os
from pathlib import Path
import subprocess
import sys

import configure as setup


def localized(key, **values):
  return setup.run(["tom-i18n", "t", key] + [f"{name}={value}" for name, value in values.items()])


def picker_rows(catalog, selected):
  # Current entries stay first, in switching order, followed by the catalog.
  keys = list(dict.fromkeys(selected + sorted(catalog, key=lambda key: catalog[key])))
  labels = {key: catalog.get(key, key) for key in keys}
  counts = Counter(labels.values())
  return {key: labels[key] + (f" ({key})" if counts[labels[key]] > 1 else "") for key in keys}


def choose(title, catalog, selected, overrides):
  rows = picker_rows(catalog, selected)
  on_change = [sys.executable, str(setup.ROOT / "default/input-methods/typing_setup.py"), "apply",
               json.dumps({"catalog": catalog, "overrides": overrides})]
  args = ["tom-menu-select", title] + list(rows.values()) + ["--", "--multiple", "--on-change", json.dumps(on_change)]
  for key in selected:
    args += ["--selected", rows[key]]
  result = subprocess.run(args, text=True, capture_output=True)
  # 1 is closing the window. Every change is saved as it is made.
  if result.returncode not in (0, 1):
    raise RuntimeError(result.stderr.strip() or "The selection menu could not open")


def input_catalog(items):
  available = {item[0]: item[1] for item in setup.available_methods()}
  catalog = {key: preset["label"] for key, preset in setup.PRESETS.items() if key != "none"}
  for name, layout in items:
    if not name.startswith("keyboard-"):
      catalog.setdefault(name, available.get(name, name))
  return catalog, available


def input_items(items, selected, overrides=None, layout="us"):
  if not any(item[0].startswith("keyboard-") for item in items):
    raise RuntimeError("The current input group has no keyboard input")
  # Retained entries keep their switching order; new engines follow them.
  kept = [item for item in items if item[0].startswith("keyboard-") or item[0] in selected]
  current = dict(items)
  return kept + [[name, (overrides or {}).get(name) or setup.engine_layout(name, layout)]
                 for name in selected if name not in current]


def set_inputs(group, layout, before, after):
  if before == after:
    return
  try:
    # Removing the active engine must return typing to the keyboard.
    setup.run(["fcitx5-remote", "-c"])
    setup.live_set(group, layout, after)
    if setup.live_group() != (group, layout, after):
      raise RuntimeError("Fcitx did not retain the input selection")
  except BaseException:
    setup.live_set(group, layout, before)
    raise


def configure_inputs():
  group, layout, items = setup.live_group()
  catalog, _ = input_catalog(items)
  current = [name for name, override in items if not name.startswith("keyboard-")]
  choose(localized("input.methods_title"), catalog, current, dict(items))


def load_engines(names, catalog):
  packages = sorted({package for name in names for package in setup.PRESETS.get(name, {}).get("packages", [])})
  absent = [package for package in packages
            if subprocess.run(["tom-pkg-present", package], capture_output=True).returncode]
  if absent or any(name not in setup.PRESETS for name in names):
    labels = ", ".join(catalog.get(name, name) for name in names)
    missing = " ".join(absent) or "its engine"
    raise RuntimeError(localized("input.install_engine", packages=missing, methods=labels))
  # Fcitx discovers engines only at startup, so one installed while it was
  # running (by an update, say) needs a restart before it can be selected.
  setup.run(["tom-restart-xcompose"])
  for name in names:
    setup.wait_ready(name)


def save_inputs(selected, overrides=None):
  group, layout, items = setup.live_group()
  catalog, available = input_catalog(items)
  missing = [name for name in selected if name not in available]
  if missing:
    load_engines(missing, catalog)
    group, layout, items = setup.live_group()
  set_inputs(group, layout, items, input_items(items, selected, overrides, layout))
  # Only a saved engine claims the CJK font fallback, and a failed font write
  # returns the group so the menu's restored checks stay true.
  config_home = Path(os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config"))
  try:
    for name in selected:
      if name in setup.PRESETS:
        setup.font_default(config_home, name)
  except BaseException:
    setup.live_set(group, layout, items)
    raise


def add_input(method):
  group, layout, items = setup.live_group()
  current = [name for name, override in items if not name.startswith("keyboard-")]
  if method not in current:
    save_inputs(current + [method])


def seed_language(method):
  # A new CJK language brings its input method only to a group without one,
  # so a Korean typist switching the interface to Japanese keeps Hangul.
  try:
    group, layout, items = setup.live_group()
    if all(name.startswith("keyboard-") for name, override in items):
      save_inputs([method])
  except (OSError, ValueError, KeyError, IndexError, RuntimeError, subprocess.CalledProcessError) as error:
    print(f"Add {setup.PRESETS[method]['label']} with tom keyboard input-methods: {error}", file=sys.stderr)
  config_home = Path(os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config"))
  setup.font_default(config_home, method)


def apply_selection(context, values):
  rows = picker_rows(context["catalog"], [])
  valid = {row: key for key, row in rows.items()}
  if not isinstance(values, list) or any(not isinstance(value, str) or value not in valid for value in values):
    raise ValueError("The menu returned an invalid selection")
  selected = list(dict.fromkeys(valid[value] for value in values))
  save_inputs(selected, context.get("overrides"))
  print(json.dumps([rows[key] for key in selected]))


def main():
  if sys.argv[1:2] == ["seed-language"] and len(sys.argv) == 3:
    seed_language(sys.argv[2])
    return
  if sys.argv[1:2] == ["add"] and len(sys.argv) == 3:
    try:
      add_input(sys.argv[2])
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
      raise SystemExit(f"Input method could not be added: {error}")
    return
  applying = sys.argv[1:2] == ["apply"] and len(sys.argv) == 4
  if not applying and sys.argv[1:] != ["input"]:
    raise SystemExit("usage: typing_setup.py input | add <method> | seed-language <method>")
  try:
    if applying:
      apply_selection(json.loads(sys.argv[2]), json.loads(sys.argv[3]))
    else:
      configure_inputs()
  except (OSError, ValueError, KeyError, IndexError, RuntimeError, subprocess.CalledProcessError) as error:
    # A failed command says why on stderr.
    reason = (getattr(error, "stderr", None) or "").strip() or str(error)
    print(reason, file=sys.stderr)
    subprocess.run(["tom-notification-send", localized("input.methods_failed"), reason], check=True)
    raise SystemExit(1)


if __name__ == "__main__":
  main()
