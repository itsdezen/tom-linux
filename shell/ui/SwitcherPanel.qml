import QtQuick
import Quickshell
import Quickshell.Wayland

// The windows or apps to go to while the switcher is in use, as pictures or
// icons. Letting go of the key goes there; Escape stays.
PanelWindow {
  id: root

  required property var shell
  readonly property var switcher: shell.switcher
  readonly property var look: shell.skin.layout.switcher
  readonly property int gap: shell.theme.geometry.spacing
  readonly property int count: switcher.entries.length
  // Pictures while they fit, then icons.
  readonly property bool previews: look.show === "previews" && count <= columnsOf(232) * Math.max(Math.floor(room.height / 190), 1)
  readonly property size cell: previews ? Qt.size(232, 182) : Qt.size(104, 104)
  readonly property size room: Qt.size((screen ? screen.width || width : width) * 0.9, (screen ? screen.height || height : height) * 0.8)
  readonly property int columns: Math.max(Math.min(count, columnsOf(cell.width)), 1)
  function columnsOf(width) { return Math.max(Math.floor((room.width - gap * 4) / width), 1) }

  objectName: "switcher"
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "tom-switcher"
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  anchors { top: true; bottom: true; left: true; right: true }

  MouseArea { anchors.fill: parent; onClicked: root.switcher.cancel() }

  FocusScope {
    anchors.fill: parent
    focus: true
    // The compositor keeps most shortcuts to itself and sends Home and End for
    // Super with an arrow key.
    Keys.onPressed: function(event) {
      var known = true
      switch (event.key) {
      case Qt.Key_Right: case Qt.Key_End: case Qt.Key_Tab: root.switcher.step(1); break
      case Qt.Key_Left: case Qt.Key_Home: case Qt.Key_Backtab: root.switcher.step(-1); break
      case Qt.Key_Down: case Qt.Key_QuoteLeft: root.switcher.stepInside(1); break
      case Qt.Key_Up: root.switcher.stepInside(-1); break
      case Qt.Key_Return: case Qt.Key_Enter: case Qt.Key_Space: root.switcher.finish(); break
      case Qt.Key_Escape: root.switcher.cancel(); break
      case Qt.Key_Q: root.switcher.quitApp(); break
      case Qt.Key_W: root.switcher.closeWindow(); break
      default: known = false
      }
      event.accepted = known
    }
    Keys.onReleased: function(event) {
      if ([Qt.Key_Meta, Qt.Key_Super_L, Qt.Key_Super_R, Qt.Key_Alt, Qt.Key_Control].indexOf(event.key) >= 0) root.switcher.finish()
    }

    Card {
      objectName: "switcher-card"
      shell: root.shell
      anchors.centerIn: parent
      width: Math.max(grid.width, 320) + root.gap * 4
      height: grid.height + caption.height + (caption.visible ? root.gap : 0) + root.gap * 4
      Accessible.role: Accessible.List
      Accessible.name: root.shell.i18n.t("shell.switcher.title", {}, "Switch windows")

      Grid {
        id: grid
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.gap * 2
        columns: root.columns
        Repeater {
          model: root.switcher.entries
          Pressable {
            id: option
            required property var modelData
            required property int index
            readonly property bool current: index === root.switcher.index
            shell: root.shell
            objectName: "switcher-" + index
            width: root.cell.width
            height: root.cell.height
            radius: shell.skin.radius.card
            highlighted: current
            opacity: modelData.minimized ? 0.55 : 1
            Accessible.role: Accessible.ListItem
            Accessible.name: modelData.name
            Accessible.selected: current
            onClicked: root.switcher.choose(index)

            AppIcon {
              visible: !root.previews
              anchors.centerIn: parent
              shell: root.shell
              size: 72
              icon: option.modelData.icon
              name: option.modelData.app
            }
            Loader {
              active: root.previews
              anchors { left: parent.left; right: parent.right; top: parent.top; bottom: label.top; margins: 8 }
              sourceComponent: WindowPicture { shell: root.shell; window: option.modelData.windows[0] }
            }
            Row {
              id: label
              visible: root.previews
              anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 8 }
              height: root.previews ? 22 : 0
              spacing: 6
              AppIcon { shell: root.shell; size: 18; icon: option.modelData.icon; name: option.modelData.app; anchors.verticalCenter: parent.verticalCenter }
              Label {
                shell: root.shell
                width: parent.width - 24
                anchors.verticalCenter: parent.verticalCenter
                text: option.modelData.name
                color: option.current ? shell.theme.colors.selection_foreground : shell.theme.colors.foreground
              }
            }
          }
        }
      }
      // The name, and which of the app's windows when it has several.
      Label {
        id: caption
        objectName: "switcher-caption"
        readonly property var entry: root.switcher.entry
        readonly property int windows: entry ? entry.windows.length : 0
        shell: root.shell
        anchors { left: parent.left; right: parent.right; top: grid.bottom; topMargin: root.gap; leftMargin: root.gap * 2; rightMargin: root.gap * 2 }
        height: root.previews && windows < 2 ? 0 : 20
        visible: height > 0
        horizontalAlignment: Text.AlignHCenter
        font.bold: true
        text: !entry || !root.switcher.target ? "" : windows > 1 ? entry.name + " \u2013 " + (root.switcher.target.title || entry.name) + " (" + (root.switcher.inner + 1) + "/" + windows + ")" : entry.name
      }
    }
  }
}
