#!/usr/bin/env python3
"""Shell-facing input source list and profile operations.

The desktop's Input Sources section and menu bar item call this helper. It
speaks the plain Fcitx5 profile format and the generic engine catalog so every
engine (including Vietnamese Telex) is handled the same way. Live Fcitx state
is read when the service is running; offline and test use falls back to the
profile's DefaultIM.
"""
import json
import os
import pwd
import re
import subprocess
import sys
import tempfile
import time
from collections import OrderedDict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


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
    # Ensure a Telex entry exists even on a tree that has not updated its JSON yet.
    if "unikey" not in engines:
        engines["unikey"] = {"id": "unikey", "label": "Vietnamese (Telex)",
                             "packages": ["fcitx5-unikey"], "font": "", "layout": "us",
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
    # actual home and session runtime directory.
    runtime = os.environ.get("XDG_RUNTIME_DIR", "")
    if not runtime.startswith("/run/user/"):
        return False
    try:
        real_home = pwd.getpwuid(os.getuid()).pw_dir
    except KeyError:
        return False
    return os.path.realpath(os.environ.get("HOME") or "") == os.path.realpath(real_home)


def fcitx_state():
    if not live_allowed():
        return None, None
    try:
        done = subprocess.run(["fcitx5-remote", "--check"], capture_output=True, text=True, timeout=1)
        if done.returncode != 0:
            return None, None
        current = subprocess.run(["fcitx5-remote", "-n"], capture_output=True, text=True, timeout=1)
        active = subprocess.run(["fcitx5-remote"], capture_output=True, text=True, timeout=1)
        name = current.stdout.strip() if current.returncode == 0 else ""
        state = active.stdout.strip() if active.returncode == 0 else ""
        return name or None, state
    except (OSError, subprocess.SubprocessError):
        return None, None


def live_apply(group, items, active=None):
    if not live_allowed():
        return
    if not any(Path(p).exists() for p in ("/usr/bin/fcitx5-remote", "/usr/local/bin/fcitx5-remote")):
        return
    name, state = fcitx_state()
    if state not in ("1", "2"):
        return
    try:
        sys.dont_write_bytecode = True
        sys.path.insert(0, str(ROOT / "default/input-methods"))
        import configure as setup
        layout = group.get("Default Layout") or system_layout()
        pairs = [[item["id"], item.get("layout", "")] for item in items]
        setup.live_set(group.get("Name", "Default"), layout, pairs)
        if active:
            subprocess.run(["fcitx5-remote", "-s", active], capture_output=True, timeout=2)
    except Exception:
        try:
            subprocess.run(["fcitx5-remote", "-r"], capture_output=True, timeout=2)
            if active:
                subprocess.run(["fcitx5-remote", "-s", active], capture_output=True, timeout=2)
        except (OSError, subprocess.SubprocessError):
            pass


def ensure_unikey_conf():
    path = config_home() / "fcitx5" / "conf" / "unikey.conf"
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        existing = path.read_text(encoding="utf-8") if path.exists() else ""
        if "InputMethod" not in existing:
            path.write_text((existing + "\n" if existing else "") + "InputMethod=Telex\nOutputCharset=Unicode\n", encoding="utf-8")
    except OSError:
        pass


def describe(sections, group, items):
    layout = group.get("Default Layout") or system_layout()
    labels = keyboard_labels()
    engines = catalog()
    current, active = fcitx_state()
    default_im = group.get("DefaultIM") or items[0]["id"]
    ids = [item["id"] for item in items]
    if current not in ids:
        current = default_im if default_im in ids else ids[0]
    result_items = []
    for item in items:
        name = item["id"]
        if name.startswith("keyboard-"):
            code = name[len("keyboard-"):]
            label = labels.get(code) or code
            kind = "keyboard"
        else:
            engine = engines.get(name, {})
            label = engine.get("label") or name
            kind = "engine"
        result_items.append({
            "id": name, "name": label, "kind": kind,
            "layout": item.get("layout", ""), "current": name == current,
            "removable": not (name.startswith("keyboard-") and sum(1 for x in items if x["id"].startswith("keyboard-")) <= 1)
        })
    return {
        "layout": layout,
        "live": live_allowed(),
        "current": current,
        "active": active == "2",
        "items": result_items,
        "engines": [{"id": key, "name": value.get("label") or key,
                     "layout": value.get("layout", ""), "font": value.get("font", "")}
                    for key, value in engines.items()],
    }


def main(argv):
    command = argv[0] if argv else "list"
    path, sections, group, items = profile_data()
    labels = keyboard_labels()
    engines = catalog()

    if command == "list":
        print(json.dumps(describe(sections, group, items), ensure_ascii=False))
        return 0

    def save(new_items, default_im=None, active=None, write=True):
        set_items(sections, group, new_items, default_im)
        if write:
            write_profile(sections)
            if any(item["id"] == "unikey" for item in new_items):
                ensure_unikey_conf()
            live_apply(group, new_items, active)

    if command == "add" and len(argv) >= 2:
        target = argv[1]
        if target in engines and not any(item["id"] == target for item in items):
            group_layout = (group.get("Default Layout") or system_layout())
            engine_layout = engines[target].get("layout", "")
            if not engine_layout or group_layout == engine_layout or group_layout.split("-")[0] in ("kr", "jp"):
                engine_layout = ""
            items.append({"id": target, "layout": engine_layout})
            save(items)
        return 0
    if command == "remove" and len(argv) >= 2:
        target = argv[1]
        keyboard_count = sum(1 for item in items if item["id"].startswith("keyboard-"))
        if any(item["id"] == target for item in items) and not (target.startswith("keyboard-") and keyboard_count <= 1):
            items = [item for item in items if item["id"] != target]
            default = group.get("DefaultIM")
            if default == target:
                default = items[0]["id"]
                save(items, default, active=default)
            else:
                save(items)
        return 0
    if command == "move" and len(argv) >= 3:
        target, direction = argv[1], argv[2]
        at = next((index for index, item in enumerate(items) if item["id"] == target), -1)
        if at >= 0:
            step = -1 if direction in ("up", "left", "previous", "-1") else 1
            to = max(0, min(len(items) - 1, at + step))
            if to != at:
                items[at], items[to] = items[to], items[at]
                save(items)
        return 0
    if command == "activate" and len(argv) >= 2:
        target = argv[1]
        if any(item["id"] == target for item in items):
            group["DefaultIM"] = target
            write_profile(sections)
            live_apply(group, items, active=target)
        return 0
    if command == "next":
        current, _state = fcitx_state()
        ids = [item["id"] for item in items]
        if current not in ids:
            current = group.get("DefaultIM") or ids[0]
        target = ids[(ids.index(current) + 1) % len(ids)]
        group["DefaultIM"] = target
        write_profile(sections)
        live_apply(group, items, active=target)
        return 0
    if command == "current":
        data = describe(sections, group, items)
        print(json.dumps({"id": data["current"], "active": data["active"]}))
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
            save(base, base[0]["id"])
        return 0
    print("usage: input-sources.py list | add <id> | remove <id> | move <id> <up|down> | activate <id> | next | current | seed", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
