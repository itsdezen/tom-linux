import QtQuick

// A question over the window it belongs to, which waits for the answer.
Rectangle {
  id: root

  required property var shell
  property real wide: 440
  property alias name: body.name
  property alias title: body.title
  property alias glyph: body.glyph
  property alias says: body.says
  property alias cancel: body.cancel
  property alias other: body.other
  property alias accept: body.accept
  property alias danger: body.danger
  property alias ready: body.ready
  property alias focusCancel: body.focusCancel
  property bool floating: false
  default property alias content: body.content
  readonly property alias acceptButton: body.acceptButton

  // A click beside the card. Most questions want an answer and ignore it.
  signal outside()
  signal cancelled()
  signal alternative()
  signal accepted()

  color: Qt.alpha(shell.theme.colors.background, 0.7)
  Keys.onEscapePressed: cancelled()

  MouseArea { anchors.fill: parent; hoverEnabled: true; onClicked: root.outside() }

  Card {
    shell: root.shell
    floating: root.floating
    anchors.centerIn: parent
    width: Math.min(root.wide, parent.width - shell.skin.space.l * 2)
    height: body.implicitHeight + shell.skin.space.xl * 2

    MouseArea { anchors.fill: parent }
    DialogBody {
      id: body
      anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.shell.skin.space.xl }
      shell: root.shell
      onCancelled: root.cancelled()
      onAlternative: root.alternative()
      onAccepted: root.accepted()
    }
  }
}
