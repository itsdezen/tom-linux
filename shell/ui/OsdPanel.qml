import QtQuick
import Quickshell
import Quickshell.Wayland

// Shows a change of volume, light and the like for a moment, as a row or as a
// card with the name on top. It takes neither the keyboard nor clicks.
PanelWindow {
  id: root

  required property var shell
  readonly property var state: shell.osd.state || ({ glyph: "", name: "", level: -1, text: "", off: false, over: false })
  readonly property var look: shell.skin.layout.osd
  readonly property bool card: look.layout === "card"
  readonly property bool measured: state.level >= 0
  readonly property var colors: shell.theme.colors
  readonly property int pad: 16
  readonly property bool high: look.position === "top" || look.position === "top-end"
  readonly property int edge: high && shell.skin.layout.bar.position === "top" ? shell.skin.layout.bar.height + shell.skin.window.gaps_out : 67

  visible: shell.osd.shown
  color: "transparent"
  implicitWidth: card ? 260 : content.width + pad * 2
  implicitHeight: card ? (measured ? 76 : 64) : 54
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "tom-osd"
  mask: Region {}
  anchors { bottom: root.look.position === "bottom"; top: root.high; right: root.look.position === "top-end" }
  margins { bottom: root.edge; top: root.edge; right: root.shell.skin.window.gaps_out }

  Card {
    objectName: "osd"
    shell: root.shell
    anchors.fill: parent
    Accessible.role: Accessible.AlertMessage
    Accessible.name: root.state.name + ": " + root.state.text

    // The columns have fixed widths, so that nothing jumps while it changes.
    Row {
      id: content
      visible: !root.card
      anchors.centerIn: parent
      spacing: root.pad
      Glyph { anchors.verticalCenter: parent.verticalCenter; name: root.state.glyph; color: root.state.off ? root.colors.muted : root.colors.foreground; size: 22 }
      Level { anchors.verticalCenter: parent.verticalCenter; visible: root.measured; width: 150 }
      Label {
        objectName: "osd-text"
        shell: root.shell
        anchors.verticalCenter: parent.verticalCenter
        width: root.measured ? 56 : Math.min(implicitWidth, 320)
        horizontalAlignment: root.measured ? Text.AlignRight : Text.AlignLeft
        text: root.state.text
        color: root.state.over ? root.colors.red : root.colors.foreground
        font.bold: true
      }
    }

    Column {
      visible: root.card
      anchors { left: parent.left; right: parent.right; margins: root.pad; verticalCenter: parent.verticalCenter }
      spacing: 10
      Item {
        width: parent.width
        height: 18
        Label { shell: root.shell; anchors { left: parent.left; verticalCenter: parent.verticalCenter } text: root.state.name; font.bold: true }
        Label { shell: root.shell; visible: root.measured; anchors { right: parent.right; verticalCenter: parent.verticalCenter } text: root.state.text; color: root.state.over ? shell.theme.colors.red : shell.theme.colors.muted; scaleBy: 0.9 }
      }
      Row {
        width: parent.width
        spacing: 10
        Glyph { id: small; anchors.verticalCenter: parent.verticalCenter; name: root.state.glyph; color: root.colors.foreground; size: 16 }
        Level { anchors.verticalCenter: parent.verticalCenter; visible: root.measured; width: parent.width - small.width - 10 }
        Label { shell: root.shell; visible: !root.measured; width: parent.width - small.width - 10; text: root.state.text }
      }
    }
  }

  component Level: ProgressBar {
    shell: root.shell
    value: root.state.level
    tint: root.state.over ? root.colors.red : root.colors.accent
    Accessible.name: root.state.name
  }
}
