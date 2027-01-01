"""The modules in Install Software against stubs, with the real `tom modules` and
engine over a pretended pacman and systemctl; see harness.py and s0-modules-ui.sh.

Usage: modules_window.py <repository> <temporary directory> [<screenshot directory>]
"""

import json
import os
import subprocess
from pathlib import Path

from PySide6.QtCore import Qt
from PySide6.QtTest import QTest

import harness
from harness import HOME, REPO, check, finish, js, panels, shoot, wait

PC, MODULES = Path(os.environ["PC"]), Path(os.environ["MODULES"])


def window(title="Install Software"):
    return next((w for w in panels() if w.title() == title), None)


def shows(text, where=None):
    return harness.search(where or window(), f"typeof item.text === 'string' && item.text.indexOf({json.dumps(text)}) >= 0", "true") is True


def seen(text):
    return wait(lambda: shows(text))


def text_of(name, where=None):
    return harness.search(where or window(), f"item.objectName === {json.dumps(name)}", "item.text")


def click_condition(condition, where=None):
    where = where or window()
    where.requestActivate()
    wait(where.isActive, 2)

    def ready():
        harness.search(where, condition, "(function() { for (var up = item; up; up = up.parent) if (up.reveal) up.reveal(item) })()")
        place = harness.search(where, condition, "item.mapToItem(null, item.width / 2, item.height / 2)")
        return place is not None and 0 <= place.x() < where.width() and 0 <= place.y() < where.height()

    if not wait(ready, 3):
        return False
    return harness.click(where, condition)


def click(name, where=None):
    return click_condition(f"item.objectName === {json.dumps(name)}", where)


def press(code, text="", where=None):
    where = where or window()
    where.requestActivate()
    wait(where.isActive)
    for letter in text:
        QTest.keyClick(where, letter)
    if code:
        QTest.keyClick(where, code)
    QTest.qWait(50)


def cli(*arguments):
    return subprocess.run([str(REPO / "bin/tom"), "modules", *arguments], capture_output=True, text=True)


def settled(phase):
    if wait(lambda: js("catalog.job ? catalog.job.phase : ''") == phase and not js("catalog.busy"), 15):
        return True
    print("  # shown:", js("JSON.stringify([catalog.busy, catalog.refusal, catalog.job])"))
    print("  # on disk:", (HOME / ".local/state/tom/catalog-job.json").read_text())
    return False


def focused(name):
    return harness.search(window(), f"item.objectName === {json.dumps(name)}", "item.activeFocus") is True


# --- none, as Tom ships it ---------------------------------------------------------
MODULES.rename(MODULES.with_name("away"))
MODULES.mkdir()
js("settings.open('apps')")
check(wait(lambda: window("Settings") is not None)
      and click_condition("item.Accessible.name === 'Open, Modules'", window("Settings"))
      and wait(lambda: window() is not None), "Settings leads to the modules")
js("settings.close()")
check(seen("Tom has no modules yet"), "without any, that is said")
check(not click("catalog-help") and not click("modules-repair"), "and nothing is offered that does not help")
shoot("modules-empty")
MODULES.rmdir()
MODULES.with_name("away").rename(MODULES)
(MODULES / "broken").mkdir()
(MODULES / "broken/module.json").write_text("{")
js("catalog.refresh()")
check(seen("invalid JSON"), "a damaged module is reported")
(MODULES / "broken/module.json").unlink()
(MODULES / "broken").rmdir()
check(click("catalog-again") and seen("Editors and tools for programming."), "and read again")

# --- finding one ------------------------------------------------------------------------
check(shows("Podman") and not shows("The desktop itself."), "the modules are listed without parts of Tom")
check(not shows("Inkscape") and click("place-all") and seen("Inkscape") and not shows("Podman"), "apps and modules do not mix")
shoot("modules-place")
check(js("apps.list.length") == 0 and js("actions.leaves.filter(a => /podman|inkscape/i.test(a.title)).length") == 0, "no launcher or search shows what is not here")
click("catalog-search")
press(None, "neovim")
check(seen("Development") and shows("Module"), "a search finds modules by what is in them, too")
press(Qt.Key.Key_Return)
check(js("catalog.moduleId") == "dev" and seen("Docker, which is added with it"), "Enter opens it, with what it needs")
check(seen("10 MiB") and shows("docker, git") is False and shows("git, neovim") and shows("10-dev.conf"), "its sizes, programs and files")
check(wait(lambda: focused("app-change")), "the button has the keyboard")
shoot("module-page")
check(click("Show Needs") and js("catalog.moduleId") == "docker" and seen("Not together with"), "from there to what it needs")
press(Qt.Key.Key_Escape)
press(Qt.Key.Key_Escape)
check(js("catalog.openModules('nope')") == "" and js("catalog.openModules('core.desktop')") == "" and js("catalog.openModules('magic')") == "magic", "links lead to a module, wrong ones nowhere")
check(seen("which no module of Tom offers yet"), "what cannot be added says why")
check(harness.search(window(), "item.objectName === 'app-change'", "String(item.enabled)") == "false", "and has no button for it")
shoot("module-blocked")

# --- adding -----------------------------------------------------------------------------
js("catalog.close()")
wait(lambda: window() is None)
js("catalog.openModules('dev')")
check(seen("10 MiB") and wait(lambda: focused("app-change")), "back at the one that can")
press(Qt.Key.Key_Return)
check(seen("Add Development?") and shows("Also adds Docker, which it needs.") and shows("turns on docker.service"), "the question says what changes")
check(shows("Install neovim 1.0-1") and shows("Add file /etc/tom/fragments/dev/env.d/10-dev.conf"), "with all of it in a list")
check(focused("question-cancel"), "Cancel has the keyboard")
shoot("module-question")
press(Qt.Key.Key_Escape)
check(js("catalog.asking") is False and js("catalog.job") is None, "Escape changes nothing")
(PC / "hold").touch()
click("app-change")
check(seen("Add Development?") and click("question-accept") and seen("Adding Development") and seen("Downloading"), "yes starts it")
shoot("module-progress")
other = cli("add", "--yes", "podman")
check(other.returncode == 1 and "something else" in other.stderr, "one at a time, also from a terminal")
(PC / "hold").unlink()
check(settled("done") and seen("Development is added") and seen("Remove\u2026"), "it ends, and the page is about removing")
check(shows("Docker, which is here"), "what it needed is here")
runs = []
wait(lambda: runs.append(js("catalog.reading || catalog.again || catalog.modulesAgain")) or len(runs) > 5 and not any(runs[-5:]), 5)
check(not any(runs[-5:]), "and reading comes to rest")
shoot("module-added")

# --- what belongs together --------------------------------------------------------------------
js("catalog.showModule('docker')")
check(seen("It came with Development") and not click("app-change"), "what came along leaves with it")
shoot("module-along")
js("catalog.showModule('podman')")
check(seen("Remove Docker first."), "what excludes it is named")
check(click("Show Not together with") and js("catalog.moduleId") == "docker", "and one click away")

(PC / "installed").write_text((PC / "installed").read_text().replace("git\n", ""))
js("catalog.openModules('')")
js("catalog.go('modules')")
check(seen("Needs repair") and click("modules-repair") and seen("Repair your modules?") and shows("Install git 1.0-1"), "a damaged module can be repaired")
shoot("module-repair")
click("question-accept")
check(settled("done") and seen("Your modules are repaired") and wait(lambda: not shows("Needs repair")), "and is whole again")

# --- removing, and what can go wrong ---------------------------------------------------------------
js("catalog.showModule('dev')")
check(wait(lambda: js("!!catalog.plan")) and click("app-change") and seen("Remove Development?") and shows("Also removes Docker"), "removing asks, too")
check(shows("Remove docker 1.0-1") and shows("Your documents stay."), "and lists everything")
shoot("module-remove")
(PC / "badscript").touch()
click("question-accept")
check(settled("failed") and seen("A script of Development that cleans up failed"), "a failure is explained")
(PC / "badscript").unlink()
check(click("job-retry") and seen("Remove Development?") and click("question-accept") and settled("done") and seen("Development is removed"), "it can be tried again")

# The record of the engine is followed.
js("catalog.go('modules')")
done = subprocess.run([str(REPO / "bin/tom"), "module", "add", "podman"], capture_output=True, text=True,
                      env={**os.environ, "TOM_PACKAGE_BACKEND": "pacman", "TOM_SERVICE_BACKEND": "systemctl"})
check(done.returncode == 0 and seen("Added"), "what a terminal adds shows up")
js("catalog.close()")
finish()
