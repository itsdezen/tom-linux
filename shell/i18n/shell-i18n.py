#!/usr/bin/env python3
"""Offline validation and lookup for the shell's string catalogs.

The shell combines two catalogs per locale:

    i18n/<locale>.json           shared CLI strings (owned by the core i18n slice)
    shell/i18n/<locale>.json     shell-only keys, namespace shell.*

English is the base of both. Any locale catalog present is loaded generically;
a locale may omit keys or a whole catalog and the shell falls back to English
per key at run time. `validate` checks schemas and placeholder parity for every
shipped catalog. Placeholders use the same named braces as docs/architecture.md.
"""

import json
import os
import re
import sys
from pathlib import Path

BASE_LOCALE = "en"
LOCALE_RE = re.compile(r"^[a-z]{2}(-[A-Za-z0-9]+)*$")
KEY_RE = re.compile(r"^[a-z0-9][a-z0-9._-]*$")
PLACEHOLDER_RE = re.compile(r"\{([A-Za-z_][A-Za-z0-9_]*)\}")
ANY_BRACE_RE = re.compile(r"\{([^{}]*)\}")
SHELL_PREFIX = "shell."


class ShellI18nError(Exception):
    pass


def root_dir():
    override = os.environ.get("TOM_SHELL_I18N_ROOT")
    if override:
        return Path(override)
    return Path(__file__).resolve().parents[2]


def _no_duplicates(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON key: {key}")
        result[key] = value
    return result


def load_json(path):
    try:
        text = Path(path).read_text(encoding="utf-8")
    except OSError as exc:
        raise ShellI18nError(f"cannot read {path}: {exc}")
    try:
        return json.loads(text, object_pairs_hook=_no_duplicates)
    except (json.JSONDecodeError, ValueError) as exc:
        raise ShellI18nError(f"cannot parse {path}: {exc}")


def malformed_placeholders(template):
    stripped = PLACEHOLDER_RE.sub("", template)
    if "{" in stripped or "}" in stripped:
        return True
    return any(not re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", m) for m in ANY_BRACE_RE.findall(template))


def placeholders(template):
    return set(PLACEHOLDER_RE.findall(template))


def catalogs(root):
    return {
        "core": root / "i18n",
        "shell": root / "shell" / "i18n",
    }


def available_locales(directory):
    if not directory.is_dir():
        return []
    return sorted(path.stem for path in directory.glob("*.json") if LOCALE_RE.match(path.stem))


def load_catalog(directory, locale):
    path = directory / f"{locale}.json"
    if not path.is_file():
        raise ShellI18nError(f"missing catalog for locale {locale}: {path}")
    data = load_json(path)
    if not isinstance(data, dict):
        raise ShellI18nError(f"{path}: catalog must be a JSON object")
    allowed = {"format", "locale", "name", "strings"}
    unknown = sorted(set(data) - allowed)
    if unknown:
        raise ShellI18nError(f"{path}: unknown top-level properties: {', '.join(unknown)}")
    if data.get("format") != 1 or isinstance(data.get("format"), bool):
        raise ShellI18nError(f"{path}: format must be 1")
    if data.get("locale") != locale:
        raise ShellI18nError(f"{path}: locale must be {locale!r}")
    if "name" in data and (not isinstance(data["name"], str) or not data["name"]):
        raise ShellI18nError(f"{path}: name must be a non-empty string")
    strings = data.get("strings")
    if not isinstance(strings, dict):
        raise ShellI18nError(f"{path}: strings must be an object")
    for key, value in strings.items():
        if not isinstance(key, str) or not KEY_RE.match(key):
            raise ShellI18nError(f"{path}: invalid string key {key!r}")
        if not isinstance(value, str) or not value:
            raise ShellI18nError(f"{path}: string {key!r} must be a non-empty string")
    return data


def validate(root):
    errors = []
    counts = {}
    locales = []
    dirs = catalogs(root)
    for kind, directory in dirs.items():
        found = available_locales(directory)
        if BASE_LOCALE not in found:
            errors.append(f"{directory}: missing base catalog {BASE_LOCALE}.json")
            continue
        if kind == "shell":
            locales = found
        base = None
        loaded = {}
        for locale in found:
            try:
                loaded[locale] = load_catalog(directory, locale)
            except ShellI18nError as exc:
                errors.append(str(exc))
        if BASE_LOCALE not in loaded:
            continue
        base = loaded[BASE_LOCALE]["strings"]
        for key, template in base.items():
            if kind == "shell" and not key.startswith(SHELL_PREFIX):
                errors.append(f"shell/i18n/en.json: key outside {SHELL_PREFIX}*: {key}")
            if malformed_placeholders(template):
                errors.append(f"shell/i18n/en.json: string {key!r} has a malformed placeholder")
        for locale in found:
            if locale == BASE_LOCALE or locale not in loaded:
                continue
            target = loaded[locale]["strings"]
            for key, template in target.items():
                where = f"{directory.name}/{locale}.json: string {key!r}"
                if kind == "shell" and not key.startswith(SHELL_PREFIX):
                    errors.append(f"{where} is outside {SHELL_PREFIX}*")
                if malformed_placeholders(template):
                    errors.append(f"{where} has a malformed placeholder")
                    continue
                if key in base and placeholders(template) != placeholders(base[key]):
                    errors.append(
                        f"{where} placeholders {sorted(placeholders(template))} do not match "
                        f"{BASE_LOCALE}.json {sorted(placeholders(base[key]))}"
                    )
                if key not in base:
                    errors.append(f"{where} is not in {BASE_LOCALE}.json")
        counts[kind] = len(base)
    # The shell catalog must stay in its own namespace and never shadow core keys.
    if "shell" in dirs and "core" in dirs:
        try:
            core_en = load_catalog(dirs["core"], BASE_LOCALE)["strings"]
            shell_en = load_catalog(dirs["shell"], BASE_LOCALE)["strings"]
            for key in sorted(set(core_en) & set(shell_en)):
                errors.append(f"key {key!r} exists in both i18n/en.json and shell/i18n/en.json")
        except ShellI18nError:
            pass
    return errors, locales, counts


def normalize_locale(value):
    raw = str(value or "").strip()
    if not raw:
        return ""
    raw = raw.split(".", 1)[0].split("@", 1)[0].replace("_", "-")
    return raw.lower()


def resolve_locale(requested, directories, strict=False):
    locales = sorted(set(available_locales(directories["shell"])) | set(available_locales(directories["core"])))
    if requested is None:
        requested = ""
        for name in ("TOM_LANG", "LC_ALL", "LC_MESSAGES", "LANG"):
            if os.environ.get(name):
                requested = os.environ[name]
                break
    normalized = normalize_locale(requested)
    if not normalized:
        return BASE_LOCALE
    if normalized in locales:
        return normalized
    language = normalized.split("-", 1)[0]
    if language in locales:
        return language
    if strict and normalized not in ("c", "posix"):
        raise ShellI18nError(f"unknown locale: {normalized} (available: {', '.join(locales)})")
    return BASE_LOCALE


def load_merged(root, locale):
    dirs = catalogs(root)
    result = {}
    for kind in ("core", "shell"):
        base = load_catalog(dirs[kind], BASE_LOCALE)["strings"]
        target = base
        if locale != BASE_LOCALE:
            target = load_catalog(dirs[kind], locale)["strings"] if (dirs[kind] / f"{locale}.json").is_file() else {}
        for key, value in base.items():
            result[key] = target.get(key, value)
    return result


def locale_from_file(path):
    try:
        text = Path(path).read_text(encoding="utf-8")
    except OSError:
        return BASE_LOCALE
    states = {"language": ""}
    for line in text.splitlines():
        match = re.match(r"^\s*([A-Za-z0-9_.-]+)\s*=\s*(.*)$", line)
        if not match or match.group(1) != "language":
            continue
        states["language"] = re.sub(r"\s+#.*$", "", match.group(2)).strip()
    available = available_locales(catalogs(root_dir())["shell"])
    normalized = normalize_locale(states["language"])
    if not normalized:
        return BASE_LOCALE
    if normalized in available:
        return normalized
    language = normalized.split("-", 1)[0]
    return language if language in available else BASE_LOCALE


def format_text(template, values):
    def replace(match):
        name = match.group(1)
        if name not in values:
            if name == "shell.search" or "." in name:
                return match.group(0)
            raise ShellI18nError(f"missing value for placeholder: {name}")
        return str(values[name])

    return PLACEHOLDER_RE.sub(replace, template)


def parse_args(argv):
    locale = None
    json_out = False
    config = None
    positionals = []
    values = {}
    index = 0
    while index < len(argv):
        arg = argv[index]
        if arg == "--json":
            json_out = True
        elif arg == "--locale":
            index += 1
            if index >= len(argv):
                raise ShellI18nError("--locale needs a value")
            locale = argv[index]
        elif arg.startswith("--locale="):
            locale = arg.split("=", 1)[1]
        elif arg == "--config":
            index += 1
            if index >= len(argv):
                raise ShellI18nError("--config needs a value")
            config = argv[index]
        elif arg.startswith("--config="):
            config = arg.split("=", 1)[1]
        elif arg.startswith("--"):
            raise ShellI18nError(f"unknown option: {arg}")
        elif "=" in arg and positionals:
            name, value = arg.split("=", 1)
            if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name):
                raise ShellI18nError(f"invalid placeholder name: {name}")
            values[name] = value
        else:
            positionals.append(arg)
        index += 1
    return positionals, values, locale, json_out, config


USAGE = """Usage: shell-i18n.py <command> [options]

Commands:
  validate [--json]                         Validate core and shell catalogs
  missing --locale L [--json]               Keys a locale does not translate
  merged [--locale L] [--json]              All strings, English fallback
  t <key> [--locale L] [name=value ...]     Translate one key
  locale [--config FILE]                    Read the plain language.conf
"""


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv or argv[0] in ("-h", "--help"):
        print(USAGE, end="")
        return 0 if argv else 2
    command = argv[0]
    root = root_dir()
    try:
        positionals, values, locale, json_out, config = parse_args(argv[1:])
        if command == "validate":
            if positionals or values:
                raise ShellI18nError("validate takes no arguments")
            errors, locales, counts = validate(root)
            if json_out:
                print(json.dumps({"errors": errors, "locales": locales, "keys": counts, "ok": not errors},
                                 indent=2, sort_keys=True))
            elif errors:
                for error in errors:
                    print(f"shell-i18n: {error}", file=sys.stderr)
            else:
                print(f"ok - shell catalogs validate ({', '.join(locales)}; shell {counts.get('shell', 0)} keys, "
                      f"core {counts.get('core', 0)} keys)")
            return 1 if errors else 0
        if command == "missing":
            selected = resolve_locale(locale, catalogs(root), strict=locale is not None)
            # Compare the raw catalogs, because the merged lookup falls back.
            missing = []
            for kind in ("core", "shell"):
                directory = catalogs(root)[kind]
                base_strings = load_catalog(directory, BASE_LOCALE)["strings"]
                if selected == BASE_LOCALE:
                    continue
                path = directory / f"{selected}.json"
                strings = load_catalog(directory, selected)["strings"] if path.is_file() else {}
                missing.extend(sorted(set(base_strings) - set(strings)))
            missing = sorted(set(missing))
            if json_out:
                print(json.dumps({"locale": selected, "missing": missing}, indent=2, sort_keys=True))
            else:
                for key in missing:
                    print(key)
            return 1 if missing else 0
        if command == "merged":
            if positionals or values or config:
                raise ShellI18nError("merged takes no positional arguments")
            selected = resolve_locale(locale, catalogs(root), strict=locale is not None)
            strings = load_merged(root, selected)
            if json_out:
                print(json.dumps({"locale": selected, "strings": strings}, indent=2, ensure_ascii=False, sort_keys=True))
            else:
                for key, value in sorted(strings.items()):
                    print(f"{key}\t{value}")
            return 0
        if command in ("t", "translate", "get"):
            if len(positionals) != 1:
                raise ShellI18nError("translate needs one key")
            key = positionals[0]
            selected = resolve_locale(locale, catalogs(root), strict=locale is not None)
            strings = load_merged(root, selected)
            if key not in strings:
                raise ShellI18nError(f"unknown translation key: {key}")
            text = format_text(strings[key], values)
            if json_out:
                base = load_merged(root, BASE_LOCALE)
                print(json.dumps({"key": key, "locale": selected, "text": text, "fallback": key not in load_merged_raw(root, selected)},
                                 ensure_ascii=False, sort_keys=True))
            else:
                print(text)
            return 0
        if command == "locale":
            if positionals or values:
                raise ShellI18nError("locale takes no positional arguments")
            if config:
                selected = locale_from_file(config)
            else:
                home = os.environ.get("HOME", "")
                xdg = os.environ.get("XDG_CONFIG_HOME") or (f"{home}/.config" if home else "")
                path = Path(xdg) / "tom" / "language.conf" if xdg else None
                selected = locale_from_file(path) if path else BASE_LOCALE
            print(selected)
            return 0
        raise ShellI18nError(f"unknown command: {command}")
    except ShellI18nError as exc:
        print(f"shell-i18n: {exc}", file=sys.stderr)
        return 1


def load_merged_raw(root, locale):
    """The locale's own strings, without English fallback (for --json fallback)."""
    result = {}
    dirs = catalogs(root)
    for kind in ("shell", "core"):
        path = dirs[kind] / f"{locale}.json"
        if path.is_file():
            result.update(load_catalog(dirs[kind], locale)["strings"])
    return result


if __name__ == "__main__":
    sys.exit(main())
