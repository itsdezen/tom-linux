#!/usr/bin/env python3
"""What the installer lets people choose besides the profile, and what it means.

Apps, fonts and terminal tools come from install/installer/choices.json, one
option per kind, or several for `tools`. Of these only what is chosen gets
installed. Style, language, the Super key and workspace mode are settings;
Telex and the fonts for Chinese, Japanese and Korean are modules.
"""

import json
import re
from collections import namedtuple
from pathlib import Path

FILE = "install/installer/choices.json"
LANGUAGES_FILE = "install/installer/languages.json"
APPS = ("browser", "terminal", "font", "shell")
SEVERAL = "tools"
PRESET = "preset"


def load_languages():
    path = Path(__file__).resolve().parents[2] / LANGUAGES_FILE
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise ChoiceError(f"cannot read {path}: {exc}")
    options = data.get("options") if isinstance(data, dict) else None
    if not isinstance(options, list) or not options or data.get("default") != options[0].get("id"):
        raise ChoiceError(f"{path}: expected options and their first id as default")
    return data


LANGUAGES = load_languages()
SETTINGS = {
    "language": tuple(item["id"] for item in LANGUAGES["options"]),
    "style": ("classic", "sleek"),
    "super_position": ("alt", "win"),
    "workspace": ("letters", "numbers"),
}
# Yes or no; a yes adds the module.
MODULES = {"telex": "vietnamese-telex", "cjk_fonts": "cjk-fonts"}
SKEL = "etc/skel"
WEB_TYPES = ("text/html", "application/xhtml+xml", "x-scheme-handler/http", "x-scheme-handler/https")
# Default handlers for the basic desktop apps that every Tom root installs.
# The same MIME groups are exposed in Settings -> Applications.
BASE_ASSOCIATIONS = (
    ("inode/directory", "org.gnome.Nautilus.desktop"),
    ("text/plain", "org.gnome.TextEditor.desktop"),
    *((kind, "org.gnome.Loupe.desktop") for kind in (
        "image/png", "image/jpeg", "image/gif", "image/webp", "image/bmp", "image/tiff", "image/svg+xml",
        "image/x-icon", "image/heif", "image/heic", "image/avif", "image/jxl")),
    *((kind, "org.gnome.Papers.desktop") for kind in (
        "application/pdf", "image/vnd.djvu", "application/epub+zip",
        "application/vnd.oasis.opendocument.text", "application/vnd.oasis.opendocument.spreadsheet",
        "application/vnd.oasis.opendocument.presentation", "application/msword",
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "application/vnd.openxmlformats-officedocument.presentationml.presentation")),
    *((kind, "org.gnome.FileRoller.desktop") for kind in (
        "application/zip", "application/x-zip-compressed", "application/x-tar", "application/gzip",
        "application/x-gzip", "application/x-bzip2", "application/x-xz", "application/x-7z-compressed",
        "application/vnd.rar", "application/x-rar", "application/zstd", "application/x-zstd",
        "application/x-compressed-tar")),
)
# What an interactive shell of a new user reads.
SHELL_RC = {"zsh": ".zshrc", "bash": ".bashrc", "fish": ".config/fish/config.fish"}
FISH_RC = """\
# Your fish settings. Tom's defaults load first, so whatever you add below wins.
# Remove the next line to start from plain fish.
source (set -q TOM_PATH; and echo $TOM_PATH; or echo /usr/share/tom)/config/fish/config.fish
"""
MARK = "# --- chosen in the installer ---"


# One line of a list. With a `reason` it is shown, but cannot be chosen.
Option = namedtuple("Option", "id text reason", defaults=("",))


class ChoiceError(Exception):
    pass


def load(repo):
    path = Path(repo) / FILE
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise ChoiceError(f"cannot read {path}: {exc}")


def defaults(table):
    chosen = {kind: values[0] for kind, values in SETTINGS.items()}
    chosen.update({kind: table[kind]["default"] for kind in APPS})
    chosen.update({SEVERAL: list(table[SEVERAL]["default"]),
                   PRESET: table[PRESET]["default"], **dict.fromkeys(MODULES, False)})
    return chosen


def option(table, kind, name):
    for item in table[kind]["options"]:
        if item["id"] == name:
            return item
    raise ChoiceError(f"unknown {kind.rstrip('s')}: {name!r} (use "
                      + ", ".join(item["id"] for item in table[kind]["options"]) + ")")


def offered(table, kind, arch, available=None):
    """The options for an architecture, without those whose packages are missing."""
    return [
        item for item in table[kind]["options"]
        if arch in item.get("architectures", [arch])
        and (available is None or all(name in available for name in item["packages"]))
    ]


def shell_allowed(item, shell):
    return "shells" not in item or shell in item["shells"]


def presets(table, shell):
    return [item for item in table[PRESET]["options"] if shell_allowed(item, shell)]


def preset_tools(table, preset_id, shell):
    item = option(table, PRESET, preset_id)
    if not shell_allowed(item, shell):
        raise ChoiceError(f"{preset_id} is not available for {shell}")
    return list(item["tools"])


def preset_for(table, shell, tools):
    wanted = sorted(tools)
    for item in presets(table, shell):
        if sorted(item["tools"]) == wanted:
            return item["id"]
    return "custom"


def unavailable(table, kind, arch, available=None):
    """{id: the architectures that have it, or none if only the mirror lacks it}
    of the options that are not offered."""
    there = offered(table, kind, arch, available)
    return {
        item["id"]: item["architectures"] if arch not in item.get("architectures", [arch]) else []
        for item in table[kind]["options"] if item not in there
    }


def modules(chosen):
    return [module for kind, module in MODULES.items() if chosen[kind]]


def check(table, chosen, arch):
    """Return a complete, valid selection; what is not named keeps its default."""
    result = defaults(table)
    unknown = sorted(set(chosen) - set(result))
    if unknown:
        raise ChoiceError("unknown choice: " + ", ".join(unknown))
    result.update({key: value for key, value in chosen.items() if value is not None})
    for kind, values in SETTINGS.items():
        if result[kind] not in values:
            choices = "one of the 69 languages" if kind == "language" else ", ".join(values)
            raise ChoiceError(f"unknown {kind.replace('_', ' ')}: {result[kind]!r} (use {choices})")
    for kind in MODULES:
        if not isinstance(result[kind], bool):
            raise ChoiceError(f"{kind} must be true or false")
    for kind in APPS:
        if arch not in option(table, kind, result[kind]).get("architectures", [arch]):
            raise ChoiceError(f"{result[kind]} is not available for {arch}")
    shell = result["shell"]
    preset_id = result.get(PRESET)
    tools = result[SEVERAL]
    if chosen.get(SEVERAL) is None and preset_id not in (None, "", "custom"):
        try:
            tools = preset_tools(table, preset_id, shell)
        except ChoiceError:
            tools = []
    if not isinstance(tools, list) or any(not isinstance(name, str) for name in tools):
        raise ChoiceError("tools must be a list of names")
    order = [item["id"] for item in table[SEVERAL]["options"]]
    for name in tools:
        item = option(table, SEVERAL, name)
        if arch not in item.get("architectures", [arch]):
            raise ChoiceError(f"{name} is not available for {arch}")
        if not shell_allowed(item, shell):
            raise ChoiceError(f"{name} needs {', '.join(item['shells'])}")
    result[SEVERAL] = sorted(set(tools), key=order.index)
    preset_ids = {item["id"] for item in table[PRESET]["options"]} | {"custom"}
    if preset_id is None or preset_id == "":
        preset_id = preset_for(table, shell, result[SEVERAL])
    elif preset_id not in preset_ids:
        raise ChoiceError(f"unknown preset: {preset_id!r} (use "
                          + ", ".join(sorted(preset_ids)) + ")")
    elif preset_id != "custom":
        item = option(table, PRESET, preset_id)
        if not shell_allowed(item, shell):
            raise ChoiceError(f"{preset_id} preset needs {', '.join(item['shells'])}")
        if sorted(item["tools"]) != sorted(result[SEVERAL]):
            preset_id = "custom"
    result[PRESET] = preset_id
    return result


def packages(table, chosen):
    """(packages of the chosen options, packages only other options have).

    Tools are additive and never remove another package. Choices marked
    `always` stay even when another option of their kind is chosen.
    """
    wanted, others = [], []
    for kind in (*APPS, SEVERAL):
        names = chosen[kind] if kind == SEVERAL else [chosen[kind]]
        for item in table[kind]["options"]:
            if item["id"] in names:
                wanted.extend(item["packages"])
            elif kind != SEVERAL and not item.get("always"):
                others.extend(item["packages"])
    return wanted, [name for name in others if name not in wanted]


def add_arguments(parser):
    """The same options for tom-installer and tom-root-build."""
    parser.add_argument("--language", help="language of the installer and the desktop: a code from the 69 languages of Settings (default: en)")
    parser.add_argument("--style", help="look of the desktop: classic (default) or sleek")
    parser.add_argument("--super-position", dest="super_position",
                        help="where Super is on a PC keyboard: alt (default; next to the space bar, like Command) "
                             "or win")
    parser.add_argument("--workspace",
                        help="workspace mode of the desktop: letters (default; work, entertain, random) "
                             "or numbers (workspaces 1-9)")
    parser.add_argument("--telex", dest="telex", action="store_true", default=None,
                        help="Vietnamese typing with Telex; Ctrl+Space turns it on and off")
    parser.add_argument("--no-telex", dest="telex", action="store_false")
    parser.add_argument("--cjk-fonts", dest="cjk_fonts", action="store_true", default=None,
                        help="fonts for Chinese, Japanese and Korean text (about 300 MB)")
    parser.add_argument("--no-cjk-fonts", dest="cjk_fonts", action="store_false")
    parser.add_argument("--browser", help="firefox (default; the only preinstalled browser)")
    parser.add_argument("--terminal", help="foot (default and only option)")
    parser.add_argument("--font", help="font of terminals and code: fantasque-sans-mono (default), maple-mono or "
                                       "jetbrains-mono")
    parser.add_argument("--shell", help="shell of the user: zsh (default), bash or fish")
    parser.add_argument("--tool", action="append",
                        help="offline terminal tool to install and set up (repeatable): starship, oh-my-zsh, "
                             "fzf, zoxide, fastfetch, btop, tmux, lazygit, superfile or eza")
    parser.add_argument("--tool-preset", dest="tool_preset",
                        help="starting tool set (UI helper; the explicit tool list is stored): none, modern-shell, "
                             "oh-my-zsh or terminal-essentials")


def shell_lines(table, chosen):
    shell = chosen["shell"]
    order = [item["id"] for item in table[SEVERAL]["options"]]
    names = sorted(chosen[SEVERAL], key=lambda name: (name != "oh-my-zsh", order.index(name) if name in order else len(order)))
    lines = []
    for name in names:
        if name == "oh-my-zsh":
            if shell != "zsh":
                continue
            lines.append(
                'if [ -d /usr/share/oh-my-zsh ]; then export ZSH=/usr/share/oh-my-zsh; '
                'ZSH_THEME="robbyrussell"; ZSH_CUSTOM="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"; '
                'source "$ZSH/oh-my-zsh.sh"; '
                'source /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh; '
                'source /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh; fi'
            )
            continue
        init = option(table, SEVERAL, name).get("init", {}).get(shell)
        if not init:
            continue
        if shell == "fish":
            lines.append(f"command -q {name}; and {init} | source")
        else:
            lines.append(f'command -v {name} >/dev/null && eval "$({init})"')
    return lines


def keyboard_conf(table, chosen, existing=""):
    """keyboard.conf lines for the installer settings, merging an existing file.

    The default workspace (letters) and Super position (alt) need no line.
    Existing lines, including a super-position written earlier, are kept.
    """
    base = defaults(table)
    wanted = []
    if chosen["super_position"] != base["super_position"]:
        wanted.append(("super-position", chosen["super_position"]))
    if chosen["workspace"] != base["workspace"]:
        wanted.append(("workspace-mode", chosen["workspace"]))
    values = dict(wanted)
    keys = {key for key, _ in wanted}
    lines = existing.splitlines() if existing else []
    result, seen = [], set()
    for line in lines:
        match = re.match(r"^[ \t]*([A-Za-z0-9_.-]+)[ \t]*=", line)
        key = match.group(1) if match else None
        if key in keys:
            if key in seen:
                continue
            seen.add(key)
            result.append(f"{key} = {values[key]}")
        else:
            result.append(line)
    for key, value in wanted:
        if key not in seen:
            result.append(f"{key} = {value}")
    return "\n".join(result) + ("\n" if result else "")


def files(table, chosen):
    """{path: text, or None for a file that must not exist} for a new system.

    Everything a user can change later goes to /etc/skel, in the files that
    Settings writes. What equals the default leaves no file there.
    """
    def unless_default(kind, text):
        return text if chosen[kind] != defaults(table)[kind] else None

    browser, terminal = (option(table, kind, chosen[kind]) for kind in ("browser", "terminal"))
    config = f"{SKEL}/.config"
    keyboard = keyboard_conf(table, chosen)
    return {
        "etc/xdg/mimeapps.list": "[Default Applications]\n"
            + "".join(f"{kind}={browser['desktop']}\n" for kind in WEB_TYPES)
            + "".join(f"{kind}={app}\n" for kind, app in BASE_ASSOCIATIONS),
        "etc/xdg/xdg-terminals.list": terminal["desktop"] + "\n",
        f"{config}/tom/language.conf": unless_default("language", f"language = {chosen['language']}\n"),
        f"{config}/tom/style": unless_default("style", chosen["style"] + "\n"),
        f"{config}/tom/keyboard.conf": keyboard or None,
        f"{config}/tom/shell.json": unless_default(
            "terminal", json.dumps({"terminal": terminal["id"]}, indent=2) + "\n"),
        f"{config}/tom/fonts.conf": unless_default(
            "font", f"mono = {option(table, 'font', chosen['font'])['mono']}\n"),
        # The other shells have their file from packages, which does no harm unused.
        f"{SKEL}/{SHELL_RC['fish']}": FISH_RC if chosen["shell"] == "fish" else None,
    }


def shell_rc(text, lines):
    """The text of ~/.zshrc or its like with exactly these lines for the tools."""
    text = re.sub(rf"\n*{re.escape(MARK)}\n.*?{re.escape(MARK)}\n", "\n", text, flags=re.S)
    if not lines:
        return text
    return (text.rstrip("\n") + "\n\n" if text.strip() else "") + "\n".join([MARK, *lines, MARK]) + "\n"
