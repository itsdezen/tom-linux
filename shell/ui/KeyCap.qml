import QtQuick

// A shortcut such as "Super+Shift+C", drawn as keys.
Row {
  id: root

  required property var shell
  property string keys
  // "+" itself can be the last key.
  readonly property var parts: keys === "" ? [] : keys.replace(/\+\+$/, "+Plus").split("+")

  spacing: 4
  Accessible.role: Accessible.StaticText
  Accessible.name: keys

  Repeater {
    model: root.parts
    Rectangle {
      required property string modelData
      width: Math.max(name.implicitWidth + 16, height)
      height: name.implicitHeight + 8
      radius: root.shell.skin.radius.badge
      color: root.shell.theme.colors.surface_raised
      border.width: 1
      border.color: root.shell.theme.colors.border
      Label { id: name; shell: root.shell; anchors.centerIn: parent; text: parent.modelData; scaleBy: 0.88 }
    }
  }
}
