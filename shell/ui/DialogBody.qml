import QtQuick

// What every question has: a title, what follows from the answer, and buttons.
// Cancel has the focus unless the owner gives it to something else, Escape is
// Cancel, and Left and Right walk through the buttons.
Column {
  id: root

  required property var shell
  // Names the parts for tests: <name>-title, -cancel, -other and -accept.
  property string name: "question"
  property string title
  property string glyph
  // The question for a screen reader.
  property string says: title
  property string cancel: shell.i18n.t("shell.common.cancel", {}, "Cancel")
  property string other
  property string accept
  property bool danger: false
  property bool ready: true
  property bool focusCancel: true
  default property alias content: body.data
  readonly property alias acceptButton: yes

  signal cancelled()
  signal alternative()
  signal accepted()

  spacing: shell.skin.space.xl
  Accessible.role: Accessible.Dialog
  Accessible.name: says
  Keys.onEscapePressed: cancelled()

  Column {
    width: parent.width
    spacing: root.shell.skin.space.s

    Row {
      width: parent.width
      spacing: root.shell.skin.space.m
      Glyph {
        id: picture
        anchors.verticalCenter: parent.verticalCenter
        visible: root.glyph !== ""
        name: root.glyph
        size: 20
        color: root.shell.theme.colors.foreground
      }
      Label {
        objectName: root.name + "-title"
        shell: root.shell
        width: parent.width - (picture.visible ? picture.width + parent.spacing : 0)
        text: root.title
        font.bold: true
        wrapMode: Text.Wrap
        scaleBy: 1.17
      }
    }
    Column {
      id: body
      width: parent.width
      spacing: root.shell.skin.space.m
      visible: children.length > 0
    }
  }
  Row {
    anchors.right: parent.right
    spacing: root.shell.skin.space.s
    Choice { id: no; objectName: root.name + "-cancel"; label: root.cancel; KeyNavigation.right: maybe; onClicked: root.cancelled(); Component.onCompleted: if (root.focusCancel) forceActiveFocus() }
    Choice { id: maybe; objectName: root.name + "-other"; label: root.other; KeyNavigation.left: no; KeyNavigation.right: yes; onClicked: root.alternative() }
    Choice {
      id: yes
      objectName: root.name + "-accept"
      label: root.accept
      primary: !root.danger
      danger: root.danger
      enabled: root.ready
      KeyNavigation.left: maybe
      onClicked: root.accepted()
    }
  }

  component Choice: PanelButton {
    shell: root.shell
    visible: label !== ""
    implicitHeight: 34
    implicitWidth: Math.max(contentWidth, 88)
  }
}
