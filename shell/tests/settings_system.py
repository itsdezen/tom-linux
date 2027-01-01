"""The Updates, About, Network and Bluetooth pages of Settings against stubs,
with the real `tom` and stand-ins for the programs it asks; see harness.py.

Usage: settings_system.py <repository> <temporary directory> [<screenshot directory>]
The scenario puts the stand-ins in <temporary directory>/bin. What they answer
is in <temporary directory>/answers.
"""

import json

from PySide6.QtTest import QTest

import harness
from harness import HOME, TMP, check, finish, js, panels, quickshell, shoot, wait

ANSWERS = TMP / "answers"
RECORD = HOME / ".local/state/tom/updates.json"


def window():
    return next(w for w in panels() if w.title() == "Settings")


def shows(text):
    return harness.search(window(), f"typeof item.text === 'string' && item.text.indexOf({json.dumps(text)}) >= 0", "true") is True


def click(name):
    """Click a control once it is on the screen; the page may still be growing."""
    condition = f"item.objectName === {json.dumps(name)}"

    def reached():
        place = harness.search(window(), condition, "item.mapToItem(null, 0, item.height)")
        if place is None:
            return False
        if place.y() <= window().height():
            return True
        scroll(True)
        return False
    return wait(reached) and harness.click(window(), condition)


def seen(text):
    return wait(lambda: shows(text))


def answer(name, text, code=0):
    (ANSWERS / name).write_text(text)
    (ANSWERS / f"{name}.code").write_text(str(code))


def scroll(end):
    harness.search(window(), "item.objectName === 'settings-page'", f"(item.contentY = {'Math.max(item.contentHeight - item.height, 0)' if end else '0'}, true)")
    QTest.qWait(50)


# --- updates --------------------------------------------------------------------
js("settings.open('updates')")
check(seen("Not checked yet"), "without a check nothing is claimed")
check(not shows("Up to date") and js("controls.updates") == 0, "least of all that all is well")
check(seen("before update") and shows("nap time"), "snapshots are listed")
check(shows("signed package repository") and not shows("no package servers yet"),
      "the channel explains how the signed repository follows it")
shoot("updates-unchecked")

answer("checkupdates", "".join(f"cat{n} 1-1 -> 2-1\n" for n in range(9)) + "linux 7.4-1 -> 7.5-1\nheld 1-1 -> 2-1 [ignored]\n")
check(click("Check now Not checked yet"), "a check can be started")
check(seen("10 updates available"), "it finds updates")
check(shows("cat0") and shows("1-1 → 2-1") and not shows("cat8"), "the first ones are listed")
check(shows("Checked just now") and shows("Restart the computer, for linux") and shows("Take a snapshot"), "with what installing would do")
check(wait(lambda: js("controls.updates") == 10), "the Action Center counts them, too")
shoot("updates-found")
check(click("Show all 3 more") and seen("held back"), "all of them can be shown")

answer("checkupdates", "==> ERROR: Cannot fetch updates\n", 1)
answer("nmcli", "none\n")
js("updates.check()")
check(seen("This computer is offline. Shown is what was found just now."), "offline, the last answer stays and says so")
check(shows("10 updates available") and js("updates.checking") is False, "and it can be tried again")
shoot("updates-offline")
answer("nmcli", "full\n")
js("updates.check()")
check(seen("Cannot fetch updates"), "another failure is given as it is")

# Installed elsewhere in the meantime.
answer("pacman", "".join(f"cat{n} 2-1\n" for n in range(9)) + "linux 7.4-1\nheld 1-1\n")
js("updates.refresh()")
check(seen("1 update available") and wait(lambda: js("controls.updates") == 1), "what was installed since is not offered again")

answer("checkupdates", "", 2)
js("updates.check()")
check(seen("Up to date") and not shows("Installing them would"), "no updates means up to date")
answer("checkupdates", "linux 7.4-1 -> 7.5-1\n")
harness.tom("update", "check")
check(seen("1 update available"), "a check in a terminal appears")

scroll(True)
check(click("Compare before update") and seen("remove 1 file made since, bring back 1 and restore 2"), "a snapshot can be compared")
shoot("updates-snapshot")
check(click("Hide before update") and wait(lambda: not shows("Going back would")), "and closed again")
answer("snapper", "No permissions.\n", 1)
js("updates.refresh()")
check(seen("this account may not see them"), "hidden snapshots are not called missing")
calls = (TMP / "calls").read_text()
check(all(word not in calls for word in ("-S", "undochange", "rollback", "create", "delete", "sudo")), "nothing was installed, restored or created")

js("settings.set('updates.channel', 'edge')")
check(wait(lambda: (HOME / ".config/tom/updates.conf").exists()
           and (HOME / ".config/tom/updates.conf").read_text() == "channel = edge\n"), "the channel is a line in updates.conf")
wait(lambda: not js("settings.busy"))
(HOME / ".config/tom/updates.conf").write_text("# mine\nchannel = dev\n")
check(wait(lambda: js("settings.data.settings.find(s => s.key === 'updates.channel').value") == "dev"), "and an edit there appears")

# --- about ------------------------------------------------------------------------
js("settings.open('about')")
check(seen("Nap Book 9") and shows("Cat Core 3000") and shows("16 GiB"), "the hardware is described")
check(shows("Test Arch") and shows("7.4.0-test") and shows("0.57.2") and shows("0.3.2"), "and the versions")
check(shows("Theme") and not shows("Style"), "and the theme without a style row")
check(shows("3 days, 2 hours"), "and how long it runs")
check(shows("without a driver") and shows("needs attention"), "problems are named")
shoot("about")
scroll(True)
check(click("Copy report For a request for help") and wait(lambda: "Processor: Cat Core 3000" in quickshell.clipboard), "the facts can be copied")
check("ada" not in quickshell.clipboard and "SERIAL" not in quickshell.clipboard, "without the user or a serial number")
check(js("settings.notice").startswith("Copied"), "and the window says so")

# --- network and Bluetooth ----------------------------------------------------------
for page, surface in (("network", "wifi"), ("bluetooth", "bluetooth")):
    js(f"settings.open('{page}')")
    QTest.qWait(80)
    shoot(f"settings-{page}")
    scroll(True)
    check(harness.click(window(), "item.Accessible.name === 'Open, Quick access'"), f"{page} offers its picker")
    check(js("surfaces.current") == "action-center" and js("surfaces.page") == surface, "which opens")
    js("surfaces.close()")
    js(f"surfaces.open('{surface}', null)")
    QTest.qWait(80)
    center = next(w for w in panels() if w.title() != "Settings" and harness.search(w, "item.Accessible.name === 'Advanced\\u2026' || item.text === 'Advanced\\u2026'", "true"))
    js("settings.open('about')")
    check(harness.click(center, "item.text === 'Advanced\\u2026'") and js("settings.page") == page, "and leads back")

js("settings.close()")
QTest.qWait(50)
check(js("updates.active || system.active") is False, "closed, neither page asks for anything")
finish()
