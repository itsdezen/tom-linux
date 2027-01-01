import QtQuick
import Quickshell
import Quickshell.Wayland
import "../models/DockModel.js" as DockModel

// A full-screen layer for one transient surface. It takes the keyboard while
// it is open; Escape or a click outside the content closes it.
PanelWindow {
  id: root

  required property var shell
  property color backdrop: "transparent"
  // What to leave free for the dock, which shows through: none where it hides.
  readonly property var dock: DockModel.settings(shell.skin.layout.dock, shell.config.user)
  function beside(edge) {
    return dock.enabled && !dock.autohide && dock.position === edge
      ? dock.icon_size + shell.theme.geometry.spacing * 3 + shell.skin.window.gaps_out / 2 : 0
  }
  default property alias content: scope.data

  screen: shell.surfaces.screen
  color: backdrop
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "tom-" + shell.surfaces.current
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  anchors { top: true; bottom: true; left: true; right: true }

  MouseArea {
    anchors.fill: parent
    onClicked: root.shell.surfaces.close()
  }

  FocusScope {
    id: scope
    anchors.fill: parent
    focus: true
    Keys.onEscapePressed: root.shell.surfaces.close()
  }
}
