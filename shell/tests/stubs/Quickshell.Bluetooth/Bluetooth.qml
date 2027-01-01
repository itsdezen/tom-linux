pragma Singleton
import QtQuick

// One adapter. Pairing "Phone" asks questions through bluetoothctl, which the
// test provides; "Broken" never pairs.
QtObject {
  id: root
  component Device: QtObject {
    id: device
    property string address
    property string name
    property string deviceName: name
    property string icon
    property int state: connected ? BluetoothDeviceState.Connected : BluetoothDeviceState.Disconnected
    property bool connected
    property bool paired
    property bool pairing
    property bool trusted
    property bool batteryAvailable
    property real battery
    // Not in Quickshell.
    property int cancelled
    function connect() { connected = true }
    function disconnect() { connected = false }
    function pair() {
      pairing = true
      if (name === "Broken") failing.restart()
    }
    function finishPairing() { paired = true; pairing = false }
    function cancelPair() { pairing = false; cancelled += 1 }
    function forget() { root.devices = { values: root.devices.values.filter(function(item) { return item !== device }) } }
    readonly property Timer failing: Timer { interval: 60; onTriggered: device.pairing = false }
  }
  component Adapter: QtObject { property bool enabled: true; property bool discovering; property int state: enabled ? 1 : 0 }
  readonly property Adapter defaultAdapter: Adapter {}
  readonly property Device ears: Device { address: "00:00:00:00:00:01"; name: "Cat Ears"; icon: "audio-headset"; paired: true; connected: true; batteryAvailable: true; battery: 0.8 }
  readonly property Device keys: Device { address: "00:00:00:00:00:02"; name: "Keyboard"; icon: "input-keyboard"; paired: true }
  readonly property Device phone: Device { address: "00:00:00:00:00:03"; name: "Phone"; icon: "phone" }
  readonly property Device broken: Device { address: "00:00:00:00:00:04"; name: "Broken" }
  readonly property Device unnamed: Device { address: "00:00:00:00:00:05"; name: "00-00-00-00-00-05" }
  property var devices: ({ values: [phone, unnamed, broken, keys, ears] })
}
