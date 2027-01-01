import QtQuick

// The screenshot options: the "Screenshot" part of the system menu on its own.
Overlay {
  id: root

  readonly property int gap: shell.theme.geometry.spacing

  Card {
    objectName: "capture-card"
    shell: root.shell
    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 96 }
    width: 320
    height: menu.implicitHeight + root.gap * 2

    MenuPanel {
      id: menu
      anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.gap }
      shell: root.shell
      home: "capture"
    }
  }
}
