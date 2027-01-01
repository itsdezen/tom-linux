import QtQuick
import "../ui"

// A row that states something: a title, a line below it, a value at the right,
// and a button if there is something to do.
Item {
  id: root

  required property var shell
  property string title
  property string detail
  property string value
  property string action
  property bool divided: false
  property color detailColor: shell.theme.colors.muted

  signal acted()

  implicitHeight: words.implicitHeight + 24
  height: implicitHeight

  Rectangle {
    visible: root.divided
    x: root.shell.skin.space.l
    width: parent.width - root.shell.skin.space.l * 2
    height: 1
    color: root.shell.theme.colors.border
  }
  Column {
    id: words
    anchors { left: parent.left; leftMargin: root.shell.skin.space.l; right: parent.right; rightMargin: root.shell.skin.space.l; verticalCenter: parent.verticalCenter }
    spacing: 2
    Item {
      width: parent.width
      visible: root.title !== ""
      height: Math.max(name.implicitHeight, given.implicitHeight, button.visible ? button.height : 0)
      Label {
        id: name
        shell: root.shell
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(implicitWidth, parent.width * (root.value ? 0.4 : 0.75))
        text: root.title
        elide: Text.ElideRight
      }
      Label {
        id: given
        shell: root.shell
        anchors { left: name.right; leftMargin: 12; right: parent.right; verticalCenter: parent.verticalCenter }
        horizontalAlignment: Text.AlignRight
        visible: text !== ""
        text: root.value
        color: shell.theme.colors.muted
        wrapMode: Text.Wrap
      }
      StatusButton {
        id: button
        shell: root.shell
        objectName: root.action + " " + root.title
        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        height: 28
        visible: root.action !== ""
        padding: shell.skin.space.m
        idleColor: Qt.alpha(shell.theme.colors.foreground, 0.08)
        label: root.action
        activeFocusOnTab: true
        Accessible.name: root.action + ", " + root.title
        onClicked: root.acted()
      }
    }
    Label {
      shell: root.shell
      width: parent.width
      visible: text !== ""
      text: root.detail
      color: root.detailColor
      wrapMode: Text.Wrap
      scaleBy: root.title ? 0.88 : 1
    }
  }
}
