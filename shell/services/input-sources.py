#!/usr/bin/env python3
"""Shell-facing input source list and profile operations.

The desktop's Input Sources section, menu bar item and Ctrl+Space helper call
this file. It speaks the plain Fcitx5 profile format and the generic engine
catalog so every engine (including Vietnamese Telex) is handled the same way.

Fcitx is "running" when `fcitx5-remote --check` succeeds, independent of its
active state (0 means no focused input context). The current source while it
runs is the non-empty answer to `fcitx5-remote -n`, never the profile's
DefaultIM. Switching while Fcitx runs asks it directly with `-s` and waits for
`-n` to change; profile edits go through Fcitx's own save, or are written
directly only while Fcitx is not running.

TOM_INPUT_LIVE=1 (also TOM_INPUT_TEST_LIVE=1) is the test override that allows
the live commands under a temporary HOME and a stub fcitx5-remote.
"""
from contextlib import contextmanager
import fcntl
import json
import os
import pwd
import re
import shutil
import subprocess
import sys
import tempfile
import time
from collections import OrderedDict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

# Keyboard layout codes whose compact menu-bar badge is not the first two letters.
KEYBOARD_BADGES = {
    "us": "A",
    "latam": "ES",
}


def home():
    return Path(os.environ.get("HOME") or "~").expanduser()


def config_home():
    raw = os.environ.get("XDG_CONFIG_HOME") or str(home() / ".config")
    return Path(raw)


def profile_path():
    return config_home() / "fcitx5" / "profile"


def read_json(path, fallback):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return fallback


def catalog():
    presets = read_json(ROOT / "default/input-methods/presets.json", {})
    published = read_json(ROOT / "config/i18n/input-methods.json", {})
    engines = OrderedDict()
    for key, value in presets.items():
        if key == "none":
            continue
        target = "unikey" if key in ("unikey", "telex") else key
        engine = dict(value or {})
        engine["id"] = target
        if target == "unikey":
            engine["label"] = "Vietnamese (Telex)"
        engines[target] = engine
    for key, value in published.items():
        if key == "none":
            continue
        target = "unikey" if key in ("unikey", "telex") else key
        if target not in engines:
            engines[target] = dict(value or {})
            engines[target]["id"] = target
        if target == "unikey":
            engines[target]["label"] = "Vietnamese (Telex)"
            engines[target]["config"] = value.get("config") or engines[target].get("config") or {}
        elif value.get("label"):
            engines[target]["label"] = value["label"]
        for field in ("font", "layout", "short", "badge"):
            if value.get(field):
                engines[target][field] = value[field]
    # Ensure a Telex entry exists even on a tree that has not updated its JSON yet.
    if "unikey" not in engines:
        engines["unikey"] = {"id": "unikey", "label": "Vietnamese (Telex)",
                             "packages": ["fcitx5-unikey"], "font": "", "layout": "us",
                             "short": "VI",
                             "config": {"InputMethod": "Telex", "OutputCharset": "Unicode"}}
    return engines


def keyboard_labels():
    data = read_json(ROOT / "config/i18n/keyboards.json", {})
    labels = {}
    for item in data.get("tom_layouts", []):
        labels[item.get("layout", "")] = item.get("label", "")
    for item in data.get("layouts", []):
        if item.get("input_method") == "none" and item.get("keymap") and item.get("keymap") not in labels:
            labels[item.get("keymap")] = item.get("label", "")
    labels.setdefault("us", "English (US)")
    return labels


def system_layout():
    file = Path(os.environ.get("TOM_VCONSOLE_CONF", "/etc/vconsole.conf"))
    try:
        for line in file.read_text(encoding="utf-8").splitlines():
            found = re.match(r"^\s*XKBLAYOUT\s*=\s*[\"']?([^\"'\s]+)", line)
            if found:
                return found.group(1).split(",")[0] or "us"
    except OSError:
        pass
    return "us"


def language_conf():
    values = {}
    path = config_home() / "tom" / "language.conf"
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError:
        return values
    for line in lines:
        match = re.match(r"^\s*([A-Za-z0-9_.-]+)\s*=\s*(.*)$", line)
        if match:
            value = re.sub(r"\s+#.*$", "", match.group(2)).strip()
            values[match.group(1)] = value
    return values


def region_is_vietnam(value):
    text = str(value or "").strip().lower().replace("_", "-")
    return text in ("vn", "vi-vn") or text.startswith("vi-vn") or text.startswith("vi-vn.")


def parse_profile(text):
    sections = OrderedDict()
    current = None
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        found = re.match(r"^\[([^]]+)\]$", line)
        if found:
            current = found.group(1)
            sections.setdefault(current, OrderedDict())
            continue
        if current is None or "=" not in line:
            continue
        key, value = line.split("=", 1)
        sections[current][key.strip()] = value.strip()
    return sections


def profile_data():
    path = profile_path()
    try:
        sections = parse_profile(path.read_text(encoding="utf-8"))
    except OSError:
        sections = OrderedDict()
    group = sections.get("Groups/0")
    if not group:
        layout = system_layout()
        group = OrderedDict([("Name", "Default"), ("Default Layout", layout),
                             ("DefaultIM", f"keyboard-{layout}")])
        sections["Groups/0"] = group
    if "Default Layout" not in group:
        group["Default Layout"] = system_layout()
    items = []
    index = 0
    while f"Groups/0/Items/{index}" in sections:
        item = sections[f"Groups/0/Items/{index}"]
        name = item.get("Name", "")
        if name:
            items.append({"id": name, "layout": item.get("Layout", "")})
        index += 1
    if not items:
        layout = group.get("Default Layout") or system_layout()
        items = [{"id": f"keyboard-{layout}", "layout": ""}]
        group["DefaultIM"] = items[0]["id"]
    if "GroupOrder" not in sections:
        sections["GroupOrder"] = OrderedDict([("0", group.get("Name", "Default"))])
    return path, sections, group, items


def write_profile(sections):
    path = profile_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    names = [name for name in sections if name != "GroupOrder"]
    names += [name for name in sections if name == "GroupOrder"]
    lines = []
    for name in names:
        lines.append(f"[{name}]")
        for key, value in sections[name].items():
            lines.append(f"{key}={value}")
        lines.append("")
    text = "\n".join(lines).rstrip() + "\n"
    fd, temporary = tempfile.mkstemp(prefix=".profile.", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            stream.write(text)
        os.chmod(temporary, 0o644)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def set_items(sections, group, items, default_im=None):
    for key in [key for key in sections if re.fullmatch(r"Groups/0/Items/\d+", key)]:
        del sections[key]
    for index, item in enumerate(items):
        sections[f"Groups/0/Items/{index}"] = OrderedDict([
            ("Name", item["id"]), ("Layout", item.get("layout", ""))])
    if default_im:
        group["DefaultIM"] = default_im
    if not group.get("DefaultIM"):
        group["DefaultIM"] = items[0]["id"]


def live_allowed():
    # Tests and harnesses use a temporary HOME and often a real session bus.
    # Never talk to the host's input method unless this is the login user's
    # actual home and session runtime directory, or a test explicitly opts in.
    if any(os.environ.get(name) in ("1", "true", "yes")
           for name in ("TOM_INPUT_LIVE", "TOM_INPUT_TEST_LIVE", "TOM_TEST_INPUT_LIVE")):
        return True
    runtime = os.environ.get("XDG_RUNTIME_DIR", "")
    if not runtime.startswith("/run/user/"):
        return False
    try:
        real_home = pwd.getpwuid(os.getuid()).pw_dir
    except KeyError:
        return False
    return os.path.realpath(os.environ.get("HOME") or "") == os.path.realpath(real_home)


def remote(arguments, timeout=1.5):
    program = shutil.which("fcitx5-remote")
    if not program:
        return None
    try:
        return subprocess.run([program] + list(arguments), capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.SubprocessError):
        return None


def fcitx_running():
    """Fcitx answers --check. State 0 still means no focused input context, not stopped."""
    if not live_allowed():
        return False
    done = remote(["--check"])
    return done is not None and done.returncode == 0


def fcitx_current():
    """The live current input method, or None when -n is blank/unavailable."""
    if not live_allowed():
        return None
    done = remote(["-n"])
    if done is None or done.returncode != 0:
        return None
    name = done.stdout.strip()
    return name or None


def fcitx_active_state():
    done = remote([])
    if done is None or done.returncode != 0:
        return ""
    state = done.stdout.strip()
    return state if state in ("0", "1", "2") else ""


def fcitx_state():
    if not live_allowed() or not fcitx_running():
        return None, None
    return fcitx_current(), fcitx_active_state()


@contextmanager
def state_lock():
    directory = profile_path().parent
    try:
        directory.mkdir(parents=True, exist_ok=True)
        handle = open(directory / ".tom-input-sources.lock", "a+")
    except OSError:
        yield
        return
    try:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield
    finally:
        try:
            fcntl.flock(handle, fcntl.LOCK_UN)
        finally:
            handle.close()


def setup_module():
    if "TOM_PATH" not in os.environ:
        os.environ["TOM_PATH"] = str(ROOT)
    sys.dont_write_bytecode = True
    directory = str(ROOT / "default/input-methods")
    if directory not in sys.path:
        sys.path.insert(0, directory)
    import configure as setup
    return setup


def live_set(group_name, layout, items):
    setup = setup_module()
    pairs = [[item["id"], item.get("layout", "")] for item in items]
    setup.live_set(group_name, layout, pairs)


def switch_live(target):
    if not fcitx_running():
        return False
    done = remote(["-s", target], timeout=2)
    if done is None or done.returncode != 0:
        return False
    deadline = time.monotonic() + 0.5
    while True:
        if fcitx_current() == target:
            return True
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.05)


def ensure_unikey_conf():
    path = config_home() / "fcitx5" / "conf" / "unikey.conf"
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        existing = path.read_text(encoding="utf-8") if path.exists() else ""
        if "InputMethod" not in existing:
            path.write_text((existing + "\n" if existing else "") + "InputMethod=Telex\nOutputCharset=Unicode\n", encoding="utf-8")
    except OSError:
        pass


def badge_for(name, kind, engine=None):
    if kind == "keyboard":
        code = name[len("keyboard-"):] if name.startswith("keyboard-") else name
        return KEYBOARD_BADGES.get(code, (code[:2] or "A").upper())
    engine = engine or {}
    short = str(engine.get("short") or engine.get("badge") or "").strip()
    if short:
        return short[:2].upper()
    letters = re.sub(r"[^A-Za-z0-9]", "", name)
    return (letters[:2] or "?").upper()


def describe(sections, group, items):
    layout = group.get("Default Layout") or system_layout()
    labels = keyboard_labels()
    engines = catalog()
    running = fcitx_running()
    live_name = fcitx_current() if running else None
    state = fcitx_active_state() if running else ""
    default_im = group.get("DefaultIM") or items[0]["id"]
    ids = [item["id"] for item in items]
    if running:
        current = live_name or ""
    else:
        current = default_im if default_im in ids else ids[0]
    result_items = []
    for item in items:
        name = item["id"]
        engine = {}
        if name.startswith("keyboard-"):
            code = name[len("keyboard-"):]
            label = labels.get(code) or code
            kind = "keyboard"
        else:
            engine = engines.get(name, {})
            label = engine.get("label") or name
            kind = "engine"
        short = badge_for(name, kind, engine)
        result_items.append({
            "id": name, "name": label, "kind": kind,
            "layout": item.get("layout", ""), "current": name == current,
            "removable": not (name.startswith("keyboard-") and sum(1 for x in items if x["id"].startswith("keyboard-")) <= 1),
            "short": short, "badge": short, "filled": kind == "keyboard"
        })
    return {
        "layout": layout,
        "live": live_allowed(),
        "running": running,
        "current": current,
        "active": running and state == "2",
        "items": result_items,
        "engines": [{"id": key, "name": value.get("label") or key,
                     "layout": value.get("layout", ""), "font": value.get("font", ""),
                     "short": badge_for(key, "engine", value), "badge": badge_for(key, "engine", value)}
                    for key, value in engines.items()],
    }


def save_profile_or_live(sections, group, items, default_im=None):
    set_items(sections, group, items, default_im)
    if any(item["id"] == "unikey" for item in items):
        ensure_unikey_conf()
    if fcitx_running():
        layout = group.get("Default Layout") or system_layout()
        live_set(group.get("Name", "Default"), layout, items)
    else:
        write_profile(sections)


def switch_target(ids, current):
    if current not in ids:
        return ids[0]
    return ids[(ids.index(current) + 1) % len(ids)]


def main(argv):
    command = argv[0] if argv else "list"

    if command == "list":
        path, sections, group, items = profile_data()
        print(json.dumps(describe(sections, group, items), ensure_ascii=False))
        return 0
    if command == "current":
        path, sections, group, items = profile_data()
        data = describe(sections, group, items)
        print(json.dumps({"id": data["current"], "active": data["active"], "running": data["running"]}))
        return 0
    if command == "watch":
        if not live_allowed():
            return 0
        last = None
        while True:
            name, state = fcitx_state()
            line = f"{state or ''}|{name or ''}"
            if line != last:
                print(line, flush=True)
                last = line
            time.sleep(0.5)

    if command not in ("add", "remove", "move", "activate", "next", "seed"):
        print("usage: input-sources.py list | add <id> | remove <id> | move <id> <up|down> | activate <id> | next | current | seed", file=sys.stderr)
        return 2

    with state_lock():
        path, sections, group, items = profile_data()
        engines = catalog()
        ids = [item["id"] for item in items]

        if command == "add" and len(argv) >= 2:
            target = argv[1]
            if target in engines and target not in ids:
                group_layout = (group.get("Default Layout") or system_layout())
                engine_layout = engines[target].get("layout", "")
                if not engine_layout or group_layout == engine_layout or group_layout.split("-")[0] in ("kr", "jp"):
                    engine_layout = ""
                items.append({"id": target, "layout": engine_layout})
                save_profile_or_live(sections, group, items)
            return 0

        if command == "remove" and len(argv) >= 2:
            target = argv[1]
            keyboard_count = sum(1 for item in items if item["id"].startswith("keyboard-"))
            if target in ids and not (target.startswith("keyboard-") and keyboard_count <= 1):
                items = [item for item in items if item["id"] != target]
                default = group.get("DefaultIM")
                if default == target:
                    default = items[0]["id"]
                    save_profile_or_live(sections, group, items, default)
                else:
                    save_profile_or_live(sections, group, items)
            return 0

        if command == "move" and len(argv) >= 3:
            target, direction = argv[1], argv[2]
            at = next((index for index, item in enumerate(items) if item["id"] == target), -1)
            if at >= 0:
                step = -1 if direction in ("up", "left", "previous", "-1") else 1
                to = max(0, min(len(items) - 1, at + step))
                if to != at:
                    items[at], items[to] = items[to], items[at]
                    save_profile_or_live(sections, group, items)
            return 0

        if command == "activate" and len(argv) >= 2:
            target = argv[1]
            if target not in ids:
                print(f"tom: unknown input source: {target}", file=sys.stderr)
                return 1
            if fcitx_running():
                if not switch_live(target):
                    print(f"tom: Fcitx did not switch to {target}", file=sys.stderr)
                    return 1
                return 0
            group["DefaultIM"] = target
            write_profile(sections)
            if any(item["id"] == "unikey" for item in items):
                ensure_unikey_conf()
            return 0

        if command == "next":
            if fcitx_running():
                target = switch_target(ids, fcitx_current())
                if not switch_live(target):
                    print(f"tom: Fcitx did not switch to {target}", file=sys.stderr)
                    return 1
                return 0
            default = group.get("DefaultIM") or ids[0]
            target = switch_target(ids, default)
            group["DefaultIM"] = target
            write_profile(sections)
            if any(item["id"] == "unikey" for item in items):
                ensure_unikey_conf()
            return 0

        if command == "seed":
            try:
                existing = path.read_text(encoding="utf-8")
            except OSError:
                existing = ""
            if not existing.strip():
                layout = system_layout()
                base = [{"id": f"keyboard-{layout}", "layout": ""}]
                conf = language_conf()
                region = conf.get("region") or conf.get("locale") or ""
                if region_is_vietnam(region):
                    engine = engines.get("unikey", {})
                    engine_layout = engine.get("layout", "")
                    if not engine_layout or layout == engine_layout or layout.split("-")[0] in ("kr", "jp"):
                        engine_layout = ""
                    base.append({"id": "unikey", "layout": engine_layout})
                save_profile_or_live(sections, group, base, base[0]["id"])
            return 0

    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
