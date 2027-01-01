import QtQuick

// A loading, empty, unavailable or error state, drawn the same way in both
// styles from theme colors. `state` comes from UiStateModel.js; `ready` draws
// nothing.
Rectangle {
  id: root

  required property var shell
  property var state: null
  readonly property string kind: root.state && root.state.kind ? root.state.kind : "ready"
  readonly property string text: root.state && root.state.text ? root.state.text : ""
  readonly property string icon: root.state && root.state.icon ? root.state.icon : ""
  readonly property bool alert: root.kind === "error"
  readonly property color tone: root.alert ? root.shell.theme.colors.red : root.shell.theme.colors.muted
  readonly property real pad: root.shell.theme.geometry.spacing * 1.5

  objectName: root.kind !== "ready" ? "state-" + root.kind : ""
  visible: !!root.state && !!root.state.show && root.text !== ""
  width: parent ? parent.width : 0
  height: visible ? words.implicitHeight + root.pad * 2 : 0
  radius: root.shell.skin.radius.field
  color: Qt.alpha(root.tone, 0.10)
  border.width: root.shell.theme.geometry.border_width
  border.color: Qt.alpha(root.tone, 0.35)

  Accessible.role: root.alert ? Accessible.AlertMessage : Accessible.StaticText
  Accessible.name: root.text

  Glyph {
    id: stateIcon
    anchors { left: parent.left; leftMargin: root.pad; top: parent.top; topMargin: root.pad + 2 }
    visible: root.icon !== ""
    opacity: root.kind === "loading" ? 0 : 1
    name: root.icon
    color: root.tone
    size: 14
  }
  Spinner {
    shell: root.shell
    anchors.fill: stateIcon
    visible: root.kind === "loading" && stateIcon.visible
    color: root.tone
    size: 14
  }
  Label {
    id: words
    shell: root.shell
    anchors {
      left: stateIcon.visible ? stateIcon.right : parent.left
      leftMargin: stateIcon.visible ? 8 : root.pad
      right: parent.right
      rightMargin: root.pad
      top: parent.top
      topMargin: root.pad
    }
    text: root.text
    color: root.tone
    wrapMode: Text.Wrap
    elide: Text.ElideNone
    scaleBy: 0.92
  }
}
