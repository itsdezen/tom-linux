"""Install Software and the permission dialog against stubs, with the real
`tom catalog` over a pretended pacman; see harness.py and s0-app-catalog.sh,
which writes that pacman. $PC holds its answers.

Usage: catalog_window.py <repository> <temporary directory> [<screenshot directory>]
"""

import json
import os
import subprocess
from pathlib import Path

from PySide6.QtCore import Qt
from PySide6.QtTest import QTest

import harness
from harness import HOME, REPO, check, finish, js, names, panels, quickshell, shoot, wait

PC, ROOT = Path(os.environ["PC"]), Path(os.environ["FAKE_ROOT"])
CATALOG = Path(os.environ["TOM_CATALOG_FILE"])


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
    return subprocess.run([str(REPO / "bin/tom"), "catalog", *arguments], capture_output=True, text=True)


def transactions():
    return [line for line in (PC / "calls").read_text().splitlines() if line.startswith(("-S ", "-Rns "))]


def settled(phase):
    if wait(lambda: js("catalog.job ? catalog.job.phase : ''") == phase and not js("catalog.busy"), 15):
        return True
    print("  # shown:", js("JSON.stringify([catalog.busy, catalog.refusal, catalog.job])"))
    print("  # on disk:", (HOME / ".local/state/tom/catalog-job.json").read_text())
    return False


# --- an empty catalog, as Tom ships it --------------------------------------------
apps = CATALOG.read_text()
CATALOG.write_text('{"version": 1, "apps": []}')
check(js("actions.run('software')") is True and wait(lambda: window() is not None), "Install Software opens from the menu")
check(seen("The catalog is still empty"), "an empty catalog says so")
check(not click("job-dismiss"), "and there is no change to report")
shoot("catalog-empty")
check(click("catalog-help") and js("help.topic + '.' + help.section") == "apps.terminal", "Help knows another way")
js("help.close()")

CATALOG.write_text("{broken")
js("catalog.refresh()")
check(seen("invalid catalog JSON"), "a damaged catalog is reported")
CATALOG.write_text(apps)
check(click("catalog-again") and seen("Vector graphics editor."), "and read again")

# --- finding an app ------------------------------------------------------------------
check(shows("Thunderbird") and shows("Internet") and not shows("Games"), "categories without apps are left out")
check(js("apps.list.length") == 0 and js("actions.leaves.filter(a => /inkscape/i.test(a.title)).length") == 0,
      "what is not installed is in no launcher and no search")
shoot("catalog-list")
check(click("place-network") and shows("Thunderbird") and not shows("Inkscape"), "a category shows its apps")
check(click("catalog-search"), "there is a search field")
press(None, "zzz")
check(shows("No app or module matches"), "a search without results says so")
shoot("catalog-nothing")
press(Qt.Key.Key_Escape)
press(None, "draw")
check(shows("Inkscape") and not shows("Thunderbird"), "an app is found by what it is for, in all categories")
press(Qt.Key.Key_Return)
check(js("catalog.appId") == "inkscape" and seen("Vector graphics editor."), "Enter opens it")
check(seen("6 MiB") and shows("106 MiB"), "with its exact sizes")
check(shows("installs 1 more package and updates 1 package"), "and what else it needs")
shoot("catalog-app")
press(Qt.Key.Key_Escape)
check(js("catalog.appId") == "" and shows("Results"), "Escape goes back to the results")
press(Qt.Key.Key_Escape)
press(Qt.Key.Key_Down)
press(Qt.Key.Key_Return)
check(js("catalog.appId") == "thunderbird", "arrows and Enter work in a category, too")
check(js("catalog.open('nope')") == "" and js("catalog.open('inkscape')") == "inkscape", "links lead to an app, unknown ones nowhere")

# --- the question ----------------------------------------------------------------------
check(seen("6 MiB") and wait(lambda: harness.search(window(), "item.objectName === 'app-change'", "item.activeFocus") is True), "the button has the keyboard")
press(Qt.Key.Key_Return)
check(seen("Install Inkscape?") and shows("Downloads 6 MiB.") and shows("Needs 106 MiB"), "installing asks first and says what changes")
check(harness.search(window(), "item.objectName === 'question-cancel'", "item.activeFocus") is True, "Cancel has the keyboard")
check(click("question-packages") and shows("Update zlib 1.4-1"), "every package can be seen")
shoot("catalog-question")
press(Qt.Key.Key_Escape)
check(js("catalog.asking") is False and window() is not None and transactions() == [], "Escape changes nothing")

# --- installing --------------------------------------------------------------------------
for hold in ("asking", "hold"):
    (PC / hold).touch()
click("app-change")
check(seen("Install Inkscape?") and click("question-accept"), "yes starts it")
check(wait(lambda: shows("Waiting for permission")), "the permission is waited for")
check(harness.search(window(), "item.objectName === 'app-change'", "String(item.enabled)") == "false", "and nothing else can be started")
(PC / "asking").unlink()
check(wait(lambda: shows("Downloading file 1 of 3")), "progress is shown")
shoot("catalog-progress")
other = cli("install", "--yes", "thunderbird")
check(other.returncode == 1 and "something else" in other.stderr, "nor from a terminal")
(PC / "hold").unlink()
check(settled("done") and seen("Inkscape is installed"), "it ends")
check(seen("Remove\u2026") and shows("Installed"), "and the page is about removing now")
check(len(transactions()) == 1, "one transaction was made")
shoot("catalog-installed")
check(click("job-dismiss") and not shows("Inkscape is installed"), "the outcome can be dismissed")

# --- failing, and trying again --------------------------------------------------------------
(PC / "later").touch()
(PC / "problem").write_text("error: failed to init transaction (unable to lock database)\n")
click("app-change")
check(seen("Remove Inkscape?") and shows("Your documents stay."), "removing asks, too")
shoot("catalog-remove")
click("question-accept")
check(settled("failed") and seen("Inkscape could not be removed") and shows("Another program is installing"), "a failure is explained")
check(not shows("unable to lock database") and click("job-details") and shows("unable to lock database"), "what pacman said is one click away")
shoot("catalog-failed")
(PC / "problem").write_text("")
check(click("job-retry") and seen("Remove Inkscape?"), "it can be tried again")
click("question-accept")
check(settled("done") and seen("Inkscape is removed") and seen("Install\u2026"), "and then works")

# What was agreed to is all that may happen.
click("app-change")
check(seen("Install Inkscape?"), "another question")
with (PC / "installed").open("a") as installed:
    installed.write("inkscape\n")
click("question-accept")
check(seen("Nothing was changed") and shows("already installed"), "a change that is out of date is refused")
(PC / "installed").write_text("base\nzlib\n")
click("job-dismiss")

(PC / "answer").write_text("no")
js("catalog.show('inkscape')")
check(seen("6 MiB") and click("app-change") and seen("Install Inkscape?") and click("question-accept"), "once more")
check(settled("cancelled") and seen("Nothing was changed"), "refusing the permission changes nothing")
(PC / "answer").unlink()

# --- on its own --------------------------------------------------------------------------------
(PC / "hold").touch()
click("app-change")
check(seen("Install Inkscape?") and click("question-accept") and seen("Downloading"), "a change goes on")
js("catalog.close()")
check(wait(lambda: window() is None), "while the window is closed")
(PC / "hold").unlink()
check(wait(lambda: any("Inkscape is installed" in command for command in quickshell.commands)), "and reports as a notification")
js("catalog.open('')")
check(wait(lambda: window() is not None) and not js("catalog.jobShown"), "once")
job = HOME / ".local/state/tom/catalog-job.json"
job.write_text(json.dumps({**json.loads(job.read_text()), "key": "cut", "phase": "installing", "ended_at": None}))
check(seen("Installing Inkscape") and wait(lambda: shows("This was interrupted"), 15), "a change that was cut off does not go on for ever")
click("job-dismiss")
js("catalog.close()")

js("settings.open('apps')")
check(wait(lambda: window("Settings") is not None)
      and click_condition("item.Accessible.name === 'Open, Install Software'", window("Settings"))
      and js("catalog.active") is True, "Settings links here")
js("settings.close(); catalog.close()")

# --- permission ---------------------------------------------------------------------------------
AGENT = "permission.agent"


def dialog():
    return next((w for w in panels() if harness.name(w) == "tom-permission"), None)


js("surfaces.open('menu')")
js(f"{AGENT}.ask('Installing or removing an app needs an administrator.', ['root', 'ada'])")
check(wait(lambda: dialog() is not None) and js("surfaces.current") == "", "a request for permission makes way for its dialog")
check(wait(lambda: "tom-menu" not in names()), "which has the keyboard to itself")
check(shows("needs an administrator", dialog()) and shows("Password of Ada", dialog()), "it says what for, and asks whoever sits here")
shoot("permission")
harness.key(None, "wrong")
harness.key(Qt.Key.Key_Return)
check(wait(lambda: shows("That was not right", dialog())), "a wrong password can be corrected")
check(harness.search(dialog(), "item.objectName === 'permission-password'", "'<' + item.text + '>'") == "<>", "and is not kept")
shoot("permission-wrong")
harness.key(None, "catnap")
harness.key(Qt.Key.Key_Return)
check(wait(lambda: dialog() is None) and js(f"{AGENT}.outcome + {AGENT}.answeredBy") == "allowedada", "the right one allows it")
js(f"{AGENT}.ask('Something else', ['root'])")
check(wait(lambda: dialog() is not None) and shows("Password of Root", dialog()), "others are asked if only they may")
harness.key(Qt.Key.Key_Escape)
check(wait(lambda: dialog() is None) and js(f"{AGENT}.outcome") == "cancelled", "Escape refuses")
finish()
