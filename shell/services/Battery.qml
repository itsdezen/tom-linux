import QtQuick
import Quickshell
import Quickshell.Services.UPower

// The combined battery. `present` is false on desktops.
Scope {
  readonly property var device: UPower.displayDevice
  readonly property bool present: !!device && device.ready && device.isPresent
  readonly property real level: present ? device.percentage : 0
  readonly property bool charging: present
    && (device.state === UPowerDeviceState.Charging || device.state === UPowerDeviceState.FullyCharged)
  readonly property real secondsLeft: !present ? 0 : charging ? device.timeToFull : device.timeToEmpty
}
