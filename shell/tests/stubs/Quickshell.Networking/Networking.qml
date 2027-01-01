pragma Singleton
import QtQuick

// One Wi-Fi adapter with networks of every kind. connect() works for "Home" and
// "Cafe"; "Old Router" has a saved password that is wrong.
QtObject {
  id: root
  component Net: QtObject {
    id: net
    property string name
    property real signalStrength
    property int security: WifiSecurityType.Wpa2Psk
    property bool known
    property bool connected
    property bool stateChanging
    signal connectionFailed(int reason)
    function connect() {
      stateChanging = true
      attempt.restart()
    }
    function disconnect() { connected = false }
    function forget() { connected = false; known = false }
    // Not in Quickshell: what NetworkManager does when a helper joins.
    function join() {
      root.wifi.networks.values.forEach(function(item) { item.connected = item === net })
      known = true
    }
    readonly property Timer attempt: Timer {
      interval: 60
      onTriggered: {
        net.stateChanging = false
        if (net.name === "Old Router") net.connectionFailed(ConnectionFailReason.NoSecrets)
        else net.join()
      }
    }
  }
  component Wifi: QtObject {
    readonly property int type: DeviceType.Wifi
    readonly property bool connected: networks.values.some(function(item) { return item.connected })
    property bool scannerEnabled
    property var networks
  }
  readonly property int backend: 1
  property bool wifiEnabled: true
  readonly property Net home: Net { name: "Home"; signalStrength: 0.8; known: true; connected: true }
  readonly property Net cafe: Net { name: "Cafe"; signalStrength: 0.5; security: WifiSecurityType.Open }
  readonly property Net guest: Net { name: "Neighbour"; signalStrength: 0.9; security: WifiSecurityType.Sae }
  readonly property Net office: Net { name: "Office"; signalStrength: 0.3; security: WifiSecurityType.Wpa2Eap }
  readonly property Net old: Net { name: "Old Router"; signalStrength: 0.2; known: true }
  readonly property Net nameless: Net { signalStrength: 0.9 }
  readonly property Wifi wifi: Wifi { networks: ({ values: [root.nameless, root.office, root.cafe, root.old, root.guest, root.home] }) }
  readonly property var devices: ({ values: [wifi] })
}
