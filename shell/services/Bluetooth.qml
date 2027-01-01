import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import "../models/BluetoothModel.js" as Model

// The Bluetooth adapter and its devices, from BlueZ.
Scope {
  id: root

  required property var i18n

  readonly property var adapter: Bluetooth.defaultAdapter
  readonly property bool available: !!adapter
  readonly property bool enabled: available && adapter.enabled
  readonly property var devices: available ? Bluetooth.devices.values.map(plain) : []
  readonly property var groups: Model.groups(enabled ? devices : [])
  readonly property var connected: devices.filter(function(device) { return device.connected })

  // What the user is waiting for: { address, name, kind }, `kind` being "pair"
  // or "connect"; null if nothing.
  property var task: null
  property string problem: ""
  // What the device wants to know while it pairs, from BluetoothModel.read().
  property var request: null
  readonly property string question: request ? Model.question(request, task ? task.name : "", i18n.t) : ""

  // Devices are only searched for while a picker shows them.
  property int watchers: 0
  function watch(on) {
    watchers += on ? 1 : -1
    if (watchers === 0) cancel()
  }
  readonly property bool scanning: watchers > 0 && enabled
  onScanningChanged: if (adapter && adapter.enabled) adapter.discovering = scanning

  function plain(device) {
    return { address: device.address, name: device.name || device.deviceName, icon: device.icon, connected: device.connected,
      paired: device.paired, battery: device.batteryAvailable ? device.battery : -1,
      busy: device.pairing || device.state === BluetoothDeviceState.Connecting || device.state === BluetoothDeviceState.Disconnecting }
  }

  function handle(address) {
    return Bluetooth.devices.values.find(function(device) { return device.address === address }) || null
  }

  function toggle() {
    if (!available) return
    problem = ""
    cancel()
    // BlueZ cannot switch on an adapter that rfkill blocks.
    if (adapter.state === BluetoothAdapterState.Blocked) unblock.running = true
    else adapter.enabled = !adapter.enabled
  }

  // Connect, disconnect or pair, whichever the device needs.
  function choose(address) {
    var device = handle(address)
    if (!device || task) return
    problem = ""
    if (device.connected) {
      device.disconnect()
      return
    }
    task = { address: address, name: plain(device).name, kind: device.paired ? "connect" : "pair" }
    patience.restart()
    if (device.paired) device.connect()
    else device.pair()
  }

  function answer(accepted, text) {
    if (!request) return ""
    var wrong = accepted ? Model.answerProblem(request, text, i18n.t) : ""
    if (wrong) return wrong
    var line = Model.reply(request, accepted, text)
    if (line !== null) agent.write(line + "\n")
    request = null
    if (!accepted) cancel()
    return ""
  }

  function cancel() {
    var device = task ? handle(task.address) : null
    if (device && task.kind === "pair" && !device.paired) device.cancelPair()
    else if (device && task.kind === "connect" && !device.connected) device.disconnect()
    task = null
    request = null
    patience.stop()
  }

  function forget(address) {
    var device = handle(address)
    if (device) device.forget()
  }

  // --- progress of the task ---

  readonly property var current: task ? handle(task.address) : null
  readonly property bool pairing: !!current && current.pairing
  readonly property bool paired: !!current && current.paired
  readonly property bool linked: !!current && current.connected
  readonly property bool linking: !!current && current.state === BluetoothDeviceState.Connecting

  // Later, because these steps change what the values above depend on.
  onPairedChanged: Qt.callLater(advance)
  onLinkedChanged: Qt.callLater(advance)
  function advance() {
    if (linked && task.kind === "connect") cancel()
    if (!paired || !task || task.kind !== "pair") return
    request = null
    // Trusted devices may reconnect by themselves.
    current.trusted = true
    task = { address: task.address, name: task.name, kind: "connect" }
    patience.restart()
    if (current.connected) cancel()
    else current.connect()
  }
  onPairingChanged: if (!pairing) check.restart()
  onLinkingChanged: if (!linking) check.restart()

  function fail() {
    if (!task) return
    problem = Model.failure(task.kind, task.name, i18n.t)
    cancel()
  }

  // Quickshell reports the end of an attempt and its result one after the other.
  Timer {
    id: check
    interval: 600
    onTriggered: if (root.task && !root.pairing && !root.linking && !root.linked) root.fail()
  }
  Timer { id: patience; interval: 60000; onTriggered: root.fail() }

  // Quickshell can start pairing but not answer the questions that come with
  // it. While a picker is open, bluetoothctl is the agent that passes them on.
  Process {
    id: agent
    property string rest: ""
    running: root.watchers > 0 && root.enabled
    stdinEnabled: true
    command: ["bluetoothctl", "--agent", "KeyboardDisplay"]
    onStarted: rest = ""
    stdout: SplitParser {
      // Questions do not end in a line break.
      splitMarker: ""
      onRead: function(data) {
        var found = Model.read(agent.rest, data)
        agent.rest = found.rest
        found.requests.forEach(function(request) {
          if (request.kind === "ready") {
            agent.write("default-agent\n")
            return
          }
          if (root.task && root.task.kind === "pair") {
            root.request = request.kind === "cancel" ? null : request
            return
          }
          // Nobody here started this.
          var line = Model.reply(request, false, "")
          if (line !== null) agent.write(line + "\n")
        })
      }
    }
  }

  Process {
    id: unblock
    command: ["rfkill", "unblock", "bluetooth"]
    onExited: wake.restart()
  }
  Timer { id: wake; interval: 300; onTriggered: if (root.adapter) root.adapter.enabled = true }
}
