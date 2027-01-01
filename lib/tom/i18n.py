#!/usr/bin/env python3
"""Deterministic offline string catalogs for Tom.

Catalogs are plain JSON files under i18n/<locale>.json:

    {"format": 1, "locale": "en", "name": "English", "strings": {"key": "..."}}

English is the base catalog. Missing translations fall back to English, and
placeholders use named braces such as {count}. Nothing here uses the network,
a system locale database or gettext binaries; formatting is a single pass over
the braces so inserted values are never interpreted again.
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
CATALOG_KEYS = {"format", "locale", "name", "strings"}


class I18nError(Exception):
    def __init__(self, message, code="error"):
        super().__init__(message)
        self.code = code


def catalog_dir():
    override = os.environ.get("TOM_I18N_DIR")
    if override:
        return Path(override)
    return Path(__file__).resolve().parents[2] / "i18n"


def _no_duplicate_keys(pairs):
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
        raise I18nError(f"cannot read {path}: {exc}")
    try:
        return json.loads(text, object_pairs_hook=_no_duplicate_keys)
    except (json.JSONDecodeError, ValueError) as exc:
        raise I18nError(f"cannot parse {path}: {exc}")


def available_locales(directory=None):
    directory = Path(directory) if directory else catalog_dir()
    if not directory.is_dir():
        return []
    return sorted(
        path.stem for path in directory.glob("*.json") if LOCALE_RE.match(path.stem)
    )


def normalize_locale(value):
    raw = str(value or "").strip()
    if not raw:
        return ""
    raw = raw.split(".", 1)[0].split("@", 1)[0].replace("_", "-")
    return raw.lower()


def _locale_from_env():
    for name in ("TOM_LANG", "LC_ALL", "LC_MESSAGES", "LANG"):
        value = os.environ.get(name)
        if value:
            return value
    return ""


def resolve_locale(requested=None, directory=None, strict=False):
    locales = available_locales(directory)
    if BASE_LOCALE not in locales:
        raise I18nError(f"base catalog {BASE_LOCALE}.json is missing from {directory or catalog_dir()}")
    if requested is None:
        requested = _locale_from_env()
    normalized = normalize_locale(requested)
    if not normalized:
        return BASE_LOCALE
    if normalized in locales:
        return normalized
    language = normalized.split("-", 1)[0]
    if language in locales:
        return language
    if strict and normalized not in ("c", "posix"):
        raise I18nError(f"unknown locale: {normalized} (available: {', '.join(locales)})")
    return BASE_LOCALE


def load_catalog(locale, directory=None):
    directory = Path(directory) if directory else catalog_dir()
    path = directory / f"{locale}.json"
    if not path.is_file():
        raise I18nError(f"missing catalog for locale {locale}: {path}")
    data = load_json(path)
    if not isinstance(data, dict):
        raise I18nError(f"{path.name}: catalog must be a JSON object")
    unknown = sorted(set(data) - CATALOG_KEYS)
    if unknown:
        raise I18nError(f"{path.name}: unknown top-level properties: {', '.join(unknown)}")
    if data.get("format") != 1 or isinstance(data.get("format"), bool):
        raise I18nError(f"{path.name}: format must be 1")
    if data.get("locale") != locale:
        raise I18nError(f"{path.name}: locale must be {locale!r}")
    if "name" in data and (not isinstance(data["name"], str) or not data["name"]):
        raise I18nError(f"{path.name}: name must be a non-empty string")
    strings = data.get("strings")
    if not isinstance(strings, dict):
        raise I18nError(f"{path.name}: strings must be an object")
    for key, value in strings.items():
        if not isinstance(key, str) or not KEY_RE.match(key):
            raise I18nError(f"{path.name}: invalid string key {key!r}")
        if not isinstance(value, str) or not value:
            raise I18nError(f"{path.name}: string {key!r} must be a non-empty string")
    return data


def malformed_placeholders(template):
    """Braces that are not simple named placeholders (unbalanced or invalid)."""
    stripped = PLACEHOLDER_RE.sub("", template)
    if "{" in stripped or "}" in stripped:
        return True
    return any(not re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", m) for m in ANY_BRACE_RE.findall(template))


def placeholders(template):
    return set(PLACEHOLDER_RE.findall(template))


def format_text(template, values=None):
    values = dict(values or {})

    def replace(match):
        name = match.group(1)
        if name not in values:
            raise I18nError(f"missing value for placeholder: {name}", code="missing_value")
        return str(values[name])

    return PLACEHOLDER_RE.sub(replace, template)


def translate(key, values=None, locale=None, directory=None, strict_locale=False):
    """Return (text, used_locale, fell_back). Missing keys fall back to English."""
    directory = Path(directory) if directory else catalog_dir()
    selected = resolve_locale(locale, directory, strict=strict_locale)
    base = load_catalog(BASE_LOCALE, directory)["strings"]
    if key not in base:
        raise I18nError(f"unknown translation key: {key}", code="unknown_key")
    target = base
    fell_back = selected == BASE_LOCALE
    if selected != BASE_LOCALE:
        strings = load_catalog(selected, directory)["strings"]
        if key in strings:
            target = strings
        else:
            fell_back = True
    text = target[key]
    return format_text(text, values or {}), selected, fell_back


def validate_catalogs(directory=None):
    directory = Path(directory) if directory else catalog_dir()
    errors = []
    locales = available_locales(directory)
    if BASE_LOCALE not in locales:
        return ["missing base catalog en.json"], locales
    catalogs = {}
    for locale in locales:
        try:
            catalogs[locale] = load_catalog(locale, directory)
        except I18nError as exc:
            errors.append(str(exc))
    if BASE_LOCALE not in catalogs:
        return errors, locales
    base = catalogs[BASE_LOCALE]["strings"]
    for key, template in base.items():
        if malformed_placeholders(template):
            errors.append(f"en.json: string {key!r} has a malformed placeholder")
    for locale in locales:
        if locale == BASE_LOCALE or locale not in catalogs:
            continue
        strings = catalogs[locale]["strings"]
        for key, template in strings.items():
            where = f"{locale}.json: string {key!r}"
            if malformed_placeholders(template):
                errors.append(f"{where} has a malformed placeholder")
                continue
            if key in base and placeholders(template) != placeholders(base[key]):
                errors.append(
                    f"{where} placeholders {sorted(placeholders(template))} do not match "
                    f"en.json {sorted(placeholders(base[key]))}"
                )
    return errors, locales


def missing_keys(locale, directory=None):
    directory = Path(directory) if directory else catalog_dir()
    base = load_catalog(BASE_LOCALE, directory)["strings"]
    if locale == BASE_LOCALE:
        return []
    strings = load_catalog(locale, directory)["strings"]
    return sorted(set(base) - set(strings))


def translated_strings(locale, directory=None):
    directory = Path(directory) if directory else catalog_dir()
    base = load_catalog(BASE_LOCALE, directory)["strings"]
    target = base if locale == BASE_LOCALE else load_catalog(locale, directory)["strings"]
    return {key: target.get(key, base[key]) for key in sorted(base)}


USAGE = """Usage: tom i18n <command> [options]

Commands:
  locales [--json]                         List available locale catalogs
  list [--locale LOCALE] [--json]          List keys and strings (English fallback)
  missing [--locale LOCALE] [--json]       List keys a locale has not translated
  translate <key> [--locale L] [--json] [name=value ...]
  t <key> [name=value ...]                 Translate and fill placeholders
  format <key> [name=value ...]            Fill placeholders in a translation
  validate [--json]                        Check schemas, placeholders and keys

Locale selection: --locale, then TOM_LANG, LC_ALL, LC_MESSAGES, LANG; unknown
environment locales fall back to English; any shipped catalog can be selected.
"""


def parse_args(argv):
    locale = None
    json_out = False
    positionals = []
    variables = {}
    index = 0
    while index < len(argv):
        arg = argv[index]
        if arg == "--json":
            json_out = True
        elif arg == "--locale":
            index += 1
            if index >= len(argv):
                raise I18nError("--locale needs a value")
            locale = argv[index]
        elif arg.startswith("--locale="):
            locale = arg.split("=", 1)[1]
        elif arg in ("--help", "-h"):
            print(USAGE, end="")
            raise SystemExit(0)
        elif arg.startswith("--"):
            raise I18nError(f"unknown option: {arg}")
        elif "=" in arg and positionals:
            name, value = arg.split("=", 1)
            if not PLACEHOLDER_RE.fullmatch("{" + name + "}"):
                raise I18nError(f"invalid placeholder name: {name}")
            variables[name] = value
        else:
            positionals.append(arg)
        index += 1
    return positionals, variables, locale, json_out


def command_locales(json_out):
    locales = available_locales()
    if json_out:
        print(json.dumps({"default": BASE_LOCALE, "locales": locales}, indent=2, sort_keys=True))
    else:
        for locale in locales:
            print(locale)
    return 0


def command_list(locale, json_out):
    selected = resolve_locale(locale, strict=locale is not None)
    strings = translated_strings(selected)
    if json_out:
        print(json.dumps({"locale": selected, "strings": strings}, indent=2, ensure_ascii=False, sort_keys=True))
    else:
        for key, value in strings.items():
            print(f"{key}\t{value}")
    return 0


def command_missing(locale, json_out):
    selected = resolve_locale(locale, strict=locale is not None)
    missing = missing_keys(selected)
    if json_out:
        print(json.dumps({"locale": selected, "missing": missing}, indent=2))
    else:
        for key in missing:
            print(key)
    return 1 if missing else 0


def command_translate(positionals, variables, locale, json_out):
    if len(positionals) != 1:
        raise I18nError("translate needs one key")
    key = positionals[0]
    selected = resolve_locale(locale, strict=locale is not None)
    try:
        text, selected, fell_back = translate(
            key, variables, locale=locale, strict_locale=locale is not None
        )
    except I18nError as exc:
        if exc.code == "unknown_key":
            message, _, _ = translate("cli.i18n.unknown_key", {"key": key}, locale=selected)
            raise I18nError(message)
        if exc.code == "missing_value":
            message, _, _ = translate(
                "cli.i18n.missing_value", {"name": str(exc).rsplit(": ", 1)[-1]}, locale=selected
            )
            raise I18nError(message)
        raise
    if json_out:
        print(json.dumps({"key": key, "locale": selected, "text": text, "fallback": fell_back},
                         ensure_ascii=False, sort_keys=True))
    else:
        print(text)
    return 0


def command_validate(json_out):
    errors, locales = validate_catalogs()
    if json_out:
        print(json.dumps({"errors": errors, "locales": locales, "ok": not errors}, indent=2))
    elif errors:
        for error in errors:
            print(f"tom-i18n: {error}", file=sys.stderr)
    else:
        print(f"ok - {len(locales)} locale catalogs validate ({', '.join(locales)})")
    return 1 if errors else 0


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv or argv[0] in ("--help", "-h"):
        print(USAGE, end="")
        return 0 if argv else 2
    command = argv[0]
    try:
        positionals, variables, locale, json_out = parse_args(argv[1:])
        if command == "locales":
            if positionals or variables:
                raise I18nError("locales takes no arguments")
            return command_locales(json_out)
        if command == "list":
            if positionals or variables:
                raise I18nError("list takes no positional arguments")
            return command_list(locale, json_out)
        if command == "missing":
            if positionals or variables:
                raise I18nError("missing takes no positional arguments")
            return command_missing(locale, json_out)
        if command in ("translate", "t", "get", "format"):
            if command == "format" and not variables:
                # Still allow a template with no placeholders.
                pass
            return command_translate(positionals, variables, locale, json_out)
        if command == "validate":
            if positionals or variables:
                raise I18nError("validate takes no arguments")
            return command_validate(json_out)
        raise I18nError(f"unknown command: {command} (run: tom i18n help)")
    except I18nError as exc:
        print(f"tom-i18n: {exc}", file=sys.stderr)
        return 2 if str(exc).startswith("unknown option") else 1


if __name__ == "__main__":
    sys.exit(main())
