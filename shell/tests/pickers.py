"""Use the Wi-Fi, Bluetooth, sound and power pickers against stubs; see harness.py.

Usage: pickers.py <repository> <temporary directory> [<screenshot directory>]
"""

from PySide6.QtCore import Qt
from PySide6.QtTest import QTest

from harness import TMP, check, click, finish, js, key, name, names, panels, quickshell, search, shoot, tom, wait

CALLS = TMP / "calls"


def panel():
    return next(w for w in panels() if name(w) == "tom-action-center")


def named(text):
    # Only our own controls declare a name; asking others would create one.
    return f"item.activeFocusOnTab && item.Accessible.name === '{text}'"


def shows(text):
    """Whether some visible text contains this."""
    return search(panel(), f"typeof item.text === 'string' && item.text.indexOf('{text}') >= 0", "true") is True


def press(text):
    # New items are put in place with the next frame.
    QTest.qWait(80)
    return click(panel(), named(text))


def tap(condition):
    QTest.qWait(80)
    return click(panel(), condition)


def write(text):
    window = panel()
    window.requestActivate()
    for letter in text:
        QTest.keyClick(window, letter)
    QTest.qWait(30)


def open_page(page):
    js("surfaces.close()")
    check(js(f"surfaces.open('{page}', null)") == "action-center" and js("surfaces.page") == page, f"{page} opens its page")
    QTest.qWait(60)


def calls(program):
    return [line for line in CALLS.read_text().splitlines() if line.startswith(program + " ")] if CALLS.exists() else []


def network(text):
    return f"network.handle('{text}')"


def device(address):
    return f"bluetooth.handle('00:00:00:00:00:0{address}')"


# --- pages --------------------------------------------------------------------
wait(lambda: js("controls.hasPowerMode"))
js("surfaces.open('action-center', null)")
QTest.qWait(60)
check(tap("item.objectName === 'more-wifi'") and js("surfaces.page") == "wifi", "the arrow of a tile opens its page")
key(Qt.Key.Key_Escape)
check(js("surfaces.current") == "action-center" and js("surfaces.page") == "", "Escape goes back to where the page was opened from")
key(Qt.Key.Key_Escape)
check(js("surfaces.current") == "", "and then closes")
js("surfaces.toggle('wifi', null)")
js("surfaces.toggle('sound', null)")
check(js("surfaces.page") == "sound", "another bar item changes the page")
js("surfaces.toggle('sound', null)")
check(js("surfaces.current") == "", "the same one closes it")
js("surfaces.open('wifi', null)")
QTest.qWait(60)
key(Qt.Key.Key_Escape)
check(js("surfaces.current") == "", "Escape closes a page that was opened directly")

# --- Wi-Fi ----------------------------------------------------------------------
check(js("network.wifi.scannerEnabled") is False, "nothing is searched for while no picker is open")
open_page("wifi")
check(js("network.wifi.scannerEnabled") is True, "an open picker searches")
check(js("network.networks.map(n => n.name)") == ["Home", "Old Router", "Neighbour", "Cafe", "Office"],
      "networks are sorted: connected, known, then by strength")
check(shows("Secured") and shows("Open") and shows("Work or school"), "the security of each is said")
shoot("wifi")
press("Cafe, Open")
check(js("network.joining") == "Cafe" and shows("Connecting"), "an open network is joined without a question")
check(wait(lambda: js("network.name") == "Cafe" and js("network.joining") == ""), "and becomes the current one")
press("Office, Work or school")
check(js("network.joining") == "" and shows("cannot set up yet"), "networks with accounts are explained")
press("Old Router, Saved, secured")
check(wait(lambda: js("network.asking") == "Old Router") and shows("no longer works"), "a saved password that is wrong is asked for again")
press("Cancel")
check(js("network.asking") == "" and js("network.problem") == "", "Cancel returns to the list")

press("Neighbour, Secured")
check(js("network.asking") == "Neighbour", "a secured network asks for its password")
check(wait(lambda: search(panel(), "item.objectName === 'wifi-password'", "item.activeFocus") is True), "the field has the focus")
write("short")
key(Qt.Key.Key_Return)
check(shows("at least 8") and not calls("nmcli"), "a password that cannot be right is not tried")
check(search(panel(), "item.objectName === 'wifi-password'", "item.echoMode === TextInput.Password") is True, "the password is hidden")
press("Show password")
check(search(panel(), "item.objectName === 'wifi-password'", "item.echoMode === TextInput.Normal") is True, "until it is asked for")
shoot("wifi-password")
tap("item.objectName === 'wifi-password'")
write("wrongwrong")
key(Qt.Key.Key_Return)
check(js("network.joining") == "Neighbour", "it is tried")
check(wait(lambda: shows("did not work")) and js("network.asking") == "Neighbour", "a wrong password is explained and the form stays")
js("network.join('Neighbour', 'purrpurrpurr', false, false)")
check(wait(lambda: js("network.joining") == "" and js("network.asking") == ""), "the right one ends the form")
check(js("network.once") == ["Neighbour"], "a network that is not to be remembered is on record")
check(not any("purr" in line or "wrongwrong" in line for line in calls("nmcli")), "no password is on a command line")
js(network("Neighbour") + ".join()")
QTest.qWait(60)
press("Disconnect")
check(js(network("Neighbour") + ".known") is False and js("network.once") == [], "and is forgotten when it is left")
press("Forget Home")
check(js(network("Home") + ".known") is True and shows("Forget?"), "forgetting a network asks once more")
press("Forget Home? Press again to confirm")
check(js(network("Home") + ".known") is False, "a network can be forgotten")

press("Join a hidden network…")
check(wait(lambda: search(panel(), "item.objectName === 'wifi-name'", "item.activeFocus") is True), "a hidden network asks for its name")
key(Qt.Key.Key_Return)
press("Connect")
check(shows("Enter the name"), "which is needed")
tap("item.objectName === 'wifi-name'")
write("Attic")
press("Connect")
check(wait(lambda: shows("was not found")), "a network that is not there is explained")
check(any("802-11-wireless.hidden yes" in line for line in calls("nmcli")), "it is joined as a hidden one")
press("Cancel")
tap("item.objectName === 'page-toggle'")
check(js("network.wifiEnabled") is False and shows("Wi-Fi is off"), "Wi-Fi can be turned off, and the page says so")
tap("item.objectName === 'page-toggle'")
tap("item.objectName === 'advanced'")
check(js("surfaces.current") == "" and js("settings.page") == "network", "Advanced opens the Network settings")
check(wait(lambda: js("network.watchers") == 1), "whose page has the same picker")
QTest.qWait(100)
shoot("settings-network")
js("settings.close()")
check(wait(lambda: js("network.watchers") == 0) and js("network.wifi.scannerEnabled") is False, "closing ends the search")

# --- Bluetooth --------------------------------------------------------------------
check(js("bluetooth.adapter.discovering") is False and not calls("bluetoothctl"), "Bluetooth is quiet until a picker opens")
open_page("bluetooth")
check(wait(lambda: calls("bluetoothctl")) and js("bluetooth.adapter.discovering") is True, "an open picker searches and answers questions")
check(wait(lambda: (TMP / "bluetooth-heard").read_text() == "default-agent\n"), "once it is ready to")
check(shows("Cat Ears") and shows("Connected, 80%") and shows("Phone") and not shows("00-00"), "devices are listed by name, with their battery")
check(shows("pairing mode"), "it says how to make a device appear")
shoot("bluetooth")
press("Keyboard, Not connected")
check(js(device(2) + ".connected") is True and wait(lambda: js("bluetooth.task") is None), "a paired device connects")
press("Choose the sound output")
check(js("surfaces.page") == "sound", "sound devices lead to the sound page")
key(Qt.Key.Key_Escape)

SAYS = TMP / "bluetooth-says"


def pair(text, kind):
    """Start pairing the phone, let BlueZ ask, and wait for the question."""
    if js("bluetooth.task") is None:
        press("Phone")
    SAYS.write_text(text)
    return wait(lambda: js("bluetooth.request ? bluetooth.request.kind : ''") == kind)


open_page("bluetooth")
QTest.qWait(200)
press("Phone")
check(js("bluetooth.task.kind") == "pair" and shows("Waiting for the device"), "a new device is paired")
check(pair("\x1b[0;94m[bluetooth]\x1b[0m# Request confirmation\n\r\x1b[K\x1b[0;91m[agent]\x1b[0m Confirm passkey 012345 (yes/no): ", "confirm"),
      "a code to compare is asked about")
check(shows("012345") and shows("show this code?") and not shows("agent"), "in plain words, not those of bluetoothctl")
shoot("bluetooth-confirm")
press("No")
check(js("bluetooth.task") is None and js(device(3) + ".cancelled") == 1, "No ends the pairing")
check(wait(lambda: "no" in (TMP / "bluetooth-heard").read_text().split()), "and is passed on")
check(pair("[agent] Enter PIN code: ", "pin") and wait(lambda: search(panel(), "item.objectName === 'pairing-code'", "item.activeFocus") is True),
      "a PIN can be typed")
write("0042")
shoot("bluetooth-pin")
key(Qt.Key.Key_Return)
check(wait(lambda: "0042" in (TMP / "bluetooth-heard").read_text().split()), "and is passed on")
check(pair("[agent] PIN code: 4711\n", "show") and shows("4711") and shows("Type this code"), "a code to type on the device is shown")
js(device(3) + ".finishPairing()")
check(wait(lambda: js(device(3) + ".connected") is True) and js(device(3) + ".trusted") is True, "a paired device is trusted and connected")
check(js("bluetooth.task") is None and js("bluetooth.request") is None, "and the guide ends")
check(wait(lambda: search(panel(), "item.activeFocus && item.title !== undefined", "item.title") == "Cat Ears"),
      "the focus returns to the list, not to the switch above it")
press("Broken")
check(wait(lambda: shows("did not pair")), "a device that does not pair is explained")
press("Remove Phone")
press("Remove Phone? Press again to confirm")
check(js(device(3)) is None, "a device can be removed")
tap("item.objectName === 'page-toggle'")
check(js("bluetooth.enabled") is False and shows("Bluetooth is off"), "Bluetooth can be turned off")
tap("item.objectName === 'page-toggle'")

js("bluetooth.problem = ''")
heard = (TMP / "bluetooth-heard").read_text().split().count("no")
SAYS.write_text("[agent] Accept pairing (yes/no): ")
check(wait(lambda: (TMP / "bluetooth-heard").read_text().split().count("no") > heard) and js("bluetooth.request") is None,
      "pairing that nobody here started is declined")

# --- sound and power ----------------------------------------------------------------
open_page("sound")
check(js("audio.outputs.map(o => o.label)") == ["Cat Ears", "Speakers"] and js("audio.inputs.length") == 1,
      "outputs and inputs are devices, not apps")
shoot("sound")
press("Cat Ears")
check(js("audio.sink.id") == 41 and js("audio.outputs[0].active") is True, "choosing an output switches to it")
press("Mute")
check(js("audio.muted") is True, "it can be muted")
js("audio.setVolume(0.3)")
check(js("audio.muted") is False and abs(js("audio.volume") - 0.3) < 0.001, "changing the volume turns the sound on")
open_page("power")
check(shows("Power saver") and shows("72%"), "power shows the battery and the modes")
shoot("power")
press("Performance, Full speed, more heat and noise")
check(js("controls.powerModeName") == "Performance", "choosing a mode switches to it")

# --- the same in the other style ---------------------------------------------------
tom("style", "set", "sleek")
wait(lambda: "tom-dock" in names())
for page in ("wifi", "bluetooth", "sound", "power"):
    open_page(page)
    shoot("sleek-" + page)
js("surfaces.close()")

finish()
