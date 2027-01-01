"""Platform-aware modules in Install Software against stubs; see harness.py.

The scenario provides a temporary modules directory with `gaming` (restricted
to x86_64 in the shipped catalog/modules.json) and `dev` (unrestricted), plus a
fake image manifest platform of `aarch64`. The shell detects the host through
bin/tom-hw-platform, merges the read-only catalog metadata and must show
`gaming` as unavailable with a localized reason and no Add action, while `dev`
stays addable. Switching language.conf to Vietnamese localizes both the badge
and the reason live.

Usage: modules_platform.py <repository> <temporary directory> [<screenshot directory>]
"""

import json

from PySide6.QtTest import QTest

import harness
from harness import HOME, check, finish, js, panels, shoot, wait

CONFIG = HOME / ".config/tom"
LANGUAGE = CONFIG / "language.conf"


def window():
    # The title follows the language.
    return next((w for w in panels() if w.title() in ("Install Software", "Cài phần mềm")), None)


def shows(text, where=None):
    return harness.search(where or window(), f"typeof item.text === 'string' && item.text.indexOf({json.dumps(text)}) >= 0", "true") is True


def seen(text, where=None):
    return wait(lambda: shows(text, where))


def click(name, where=None):
    where = where or window()
    condition = f"item.objectName === {json.dumps(name)}"
    harness.search(where, condition, "(function() { for (var up = item; up; up = up.parent) if (up.reveal) up.reveal(item) })()")
    QTest.qWait(50)
    return harness.click(where, condition)


# --- open modules: host detector and metadata merge -----------------------------
js("catalog.openModules('')")
check(wait(lambda: window() is not None), "Install Software opens at the modules page")
check(wait(lambda: js("catalog.host !== null && catalog.host.platform === 'aarch64' && catalog.host.arch === 'aarch64'")),
      "the read-only platform detector reports the fixture host")
check(wait(lambda: js("catalog.modules.length === 2 && catalog.modules.some(m => m.id === 'gaming')")),
      "the module listing is merged with the generated metadata")
check(js("catalog.moduleMetadata !== null"), "catalog/modules.json metadata is read")
gaming = "catalog.modules.find(m => m.id === 'gaming')"
dev = "catalog.modules.find(m => m.id === 'dev')"
check(js(f"{gaming}.compatible") is False, "gaming is incompatible on aarch64")
check(js(f"{gaming}.incompatibleKind") == "architecture", "and says it is an architecture restriction")
check(js(f"{dev}.compatible") is True, "unrestricted modules stay compatible")
check(js("catalog.modules.find(m => m.id === 'gaming').architectures.join(',')") == "x86_64",
      "the restriction is exposed on the module item")

# --- the list shows it as unavailable with the localized reason -----------------
check(seen("Gaming") and seen("Development"), "both modules are listed")
check(seen("Unavailable"), "an incompatible module has the Unavailable badge")
check(seen("Needs x86_64; this computer is aarch64."), "the list shows the English reason")
shoot("modules-platform-list")

# --- the detail page explains and offers no add action -------------------------
js("catalog.showModule('gaming')")
check(wait(lambda: js("catalog.moduleId") == "gaming"), "the incompatible module opens for reading")
check(seen("Needs x86_64; this computer is aarch64."), "the module page gives the reason")
check(wait(lambda: (harness.search(window(), "item.objectName === 'module-note'", "String(item.text || '')") or "").startswith("Needs x86_64")),
      "the note is the compatibility reason")
check(harness.search(window(), "item.objectName === 'app-change'", "true") is None,
      "there is no add button for an incompatible module")
check(js("catalog.asking") is False and js("catalog.plan") is None, "no question or plan was started")
js("catalog.ask()")
QTest.qWait(150)
check(js("catalog.asking") is False and js("catalog.plan") is None,
      "asking programmatically changes nothing either")
shoot("modules-platform-unavailable")

# --- compatible modules still behave as before ----------------------------------
js("catalog.showModule('dev')")
check(wait(lambda: js("catalog.moduleId") == "dev"), "a compatible module opens")
check(wait(lambda: harness.search(window(), "item.objectName === 'app-change'", "true") is not None),
      "it still has its Add action")
check(not shows("Needs x86_64; this computer is aarch64."), "and no incompatibility notice")
check(wait(lambda: js("!!catalog.plan")), "its plan is still made")
shoot("modules-platform-compatible")

# --- live language switch localizes the badge and reason ------------------------
CONFIG.mkdir(parents=True, exist_ok=True)
LANGUAGE.write_text("language = vi\n")
check(wait(lambda: js("i18n.locale") == "vi"), "the shell switches to Vietnamese live")
js("catalog.showModule('gaming')")
check(wait(lambda: js("catalog.moduleId") == "gaming"), "back on the incompatible module")
check(seen("Cần x86_64; máy này là aarch64."), "the reason is Vietnamese")
js("catalog.go('modules')")
check(wait(lambda: js("catalog.place") == "modules"), "back to the module list")
check(seen("Không khả dụng"), "the Unavailable badge is Vietnamese")
shoot("modules-platform-vi")

LANGUAGE.write_text("language = en\n")
check(wait(lambda: js("i18n.locale") == "en"), "switching back to English works")
check(seen("Unavailable"), "and the badge is English again")

js("catalog.close()")
finish()
