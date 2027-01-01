import QtQuick
import Quickshell
import Quickshell.Wayland
import "services"
import "ui"

// The graphical login: the lock screen with a choice of people and buttons to
// turn the computer off. config/hypr/greeter.sh starts it under greetd.
ShellRoot {
  id: root

  readonly property alias config: config
  readonly property alias skin: skin
  readonly property alias i18n: i18n
  readonly property alias battery: battery
  readonly property alias clock: clock
  readonly property alias lock: greeter
  readonly property var theme: config.theme

  Config { id: config }
  Skin { id: skin; config: config }
  I18n { id: i18n; config: config }
  Battery { id: battery }
  Greeter { id: greeter; i18n: i18n }
  SystemClock { id: clock; precision: SystemClock.Minutes }

  Variants {
    model: Quickshell.screens

    PanelWindow {
      required property var modelData

      screen: modelData
      color: root.theme.colors.background
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.namespace: "tom-greeter"
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
      anchors { top: true; bottom: true; left: true; right: true }

      LockScreen { id: face; anchors.fill: parent; shell: root }

      Choices {
        objectName: "greeter-people"
        anchors { bottom: parent.bottom; bottomMargin: 72; horizontalCenter: parent.horizontalCenter }
        visible: face.main && root.lock.people.length > 1
        shell: root
        prefix: "person-"
        options: root.lock.people.map(function(person) { return { value: person.id, label: person.name } })
        value: root.lock.user
        onChosen: function(value) {
          root.lock.choose(value)
          face.take()
        }
      }
      Row {
        anchors { bottom: parent.bottom; bottomMargin: 24; horizontalCenter: parent.horizontalCenter }
        visible: face.main
        spacing: 8
        Repeater {
          model: [
            { id: "suspend", glyph: "sleep", title: root.i18n.t("shell.menu.sleep", {}, "Sleep") },
            { id: "reboot", glyph: "restart", title: root.i18n.t("shell.greeter.restart", {}, "Restart") },
            { id: "poweroff", glyph: "power", title: root.i18n.t("shell.greeter.shut_down", {}, "Shut Down") }
          ]
          PanelButton {
            required property var modelData
            objectName: "greeter-" + modelData.id
            shell: root
            glyph: modelData.glyph
            label: modelData.title
            onClicked: Quickshell.execDetached(["systemctl", modelData.id])
          }
        }
      }
    }
  }
}
