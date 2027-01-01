import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import "../models/NetworkModel.js" as Model

// Connection state and Wi-Fi, from NetworkManager. `kind` is "wired", "wifi" or
// "none". Networks that need a password are joined by wifi-join.sh.
Scope {
  id: root

  required property var i18n

  readonly property bool available: Networking.backend !== NetworkBackendType.None
  readonly property bool wifiEnabled: Networking.wifiEnabled
  readonly property var wired: device(DeviceType.Wired, true)
  readonly property var wifi: device(DeviceType.Wifi, false)
  readonly property var networks: Model.list(wifi && wifiEnabled ? wifi.networks.values.map(plain) : [])
  readonly property var access: networks.length > 0 && networks[0].connected ? networks[0] : null
  readonly property string kind: wired ? "wired" : wifi && wifi.connected ? "wifi" : "none"
  readonly property bool online: kind !== "none"
  readonly property string name: kind === "wifi" && access ? access.name : ""
  readonly property real strength: kind === "wifi" && access ? access.strength : 0

  // The network being joined, "" if none, and what went wrong last.
  property string joining: ""
  property string problem: ""
  // The network whose password is wanted, "" if none.
  property string asking: ""
  // Networks to forget when they are left.
  property var once: []

  // Networks are only searched for while a picker shows them.
  property int watchers: 0
  function watch(on) { watchers += on ? 1 : -1 }
  readonly property bool scanning: watchers > 0 && !!wifi && wifiEnabled
  onScanningChanged: if (wifi) wifi.scannerEnabled = scanning
  onWifiChanged: if (wifi) wifi.scannerEnabled = scanning

  function device(type, connectedOnly) {
    return Networking.devices.values.find(function(item) {
      return item.type === type && (item.connected || !connectedOnly)
    }) || null
  }

  function security(type) {
    if (type === WifiSecurityType.Open || type === WifiSecurityType.Owe) return "open"
    if ([WifiSecurityType.Wpa2Psk, WifiSecurityType.WpaPsk, WifiSecurityType.Sae].indexOf(type) >= 0) return "password"
    return "enterprise"
  }

  function plain(network) {
    return { name: network.name, strength: network.signalStrength, security: security(network.security),
      known: network.known, connected: network.connected, changing: network.stateChanging }
  }

  function handle(name) {
    return wifi ? wifi.networks.values.find(function(network) { return network.name === name }) || null : null
  }

  function toggleWifi() {
    reset()
    Networking.wifiEnabled = !Networking.wifiEnabled
  }

  function reset() {
    asking = ""
    problem = ""
  }

  function choose(name) {
    if (joining) return
    var step = Model.choice(Model.find(networks, name))
    reset()
    if (step === "ask") asking = name
    else if (step === "unsupported") problem = Model.failure(step, name, i18n.t)
    else if (step === "connect") {
      joining = name
      handle(name).connect()
      patience.restart()
    }
  }

  // Returns what is wrong with the password, or "" once it is being tried.
  function join(name, password, hidden, remember) {
    if (joining) return i18n.t("shell.network.join_busy", {}, "Another network is being joined.")
    var wrong = password === "" && hidden ? "" : Model.passwordProblem(password, i18n.t)
    if (wrong) return wrong
    problem = ""
    joining = name
    helper.password = password
    helper.command = ["bash", Quickshell.shellDir + "/services/wifi-join.sh"]
      .concat(hidden ? ["--hidden"] : [], remember ? [] : ["--once"], [name])
    helper.stdinEnabled = true
    helper.running = true
    if (!remember) once = once.concat([name])
    return ""
  }

  function settle(reason) {
    var name = joining
    joining = ""
    patience.stop()
    if (!name) return
    if (reason === "connected") {
      asking = ""
      return
    }
    once = once.filter(function(item) { return item !== name })
    problem = Model.failure(reason, name, i18n.t)
    if (reason === "saved") asking = name
  }

  function disconnect(name) {
    var network = handle(name)
    if (!network) return
    if (once.indexOf(name) >= 0) forget(name)
    else network.disconnect()
  }

  function forget(name) {
    once = once.filter(function(item) { return item !== name })
    var network = handle(name)
    if (network) network.forget()
  }

  // Joining with what NetworkManager already knows.
  readonly property bool joined: joining !== "" && !helper.running && !!access && access.name === joining
  onJoinedChanged: Qt.callLater(arrive)
  function arrive() { if (joined) settle("connected") }

  Connections {
    target: root.joining && !helper.running ? root.handle(root.joining) : null
    function onConnectionFailed(reason) {
      var network = Model.find(root.networks, root.joining)
      var password = !!network && network.security === "password"
      root.settle(reason === ConnectionFailReason.WifiNetworkLost ? "missing"
        : password && (reason === ConnectionFailReason.NoSecrets || reason === ConnectionFailReason.WifiAuthTimeout) ? "saved" : "failed")
    }
  }
  Timer { id: patience; interval: 45000; onTriggered: root.settle("failed") }

  Process {
    id: helper
    property string password: ""
    stdinEnabled: true
    onStarted: {
      write(password + "\n")
      password = ""
      stdinEnabled = false
    }
    stdout: StdioCollector { id: answer }
    onExited: root.settle(answer.text.trim() || "failed")
  }
}
