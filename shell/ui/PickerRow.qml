import QtQuick

// One line of a picker: a glyph, a name, what state it is in, and buttons
// placed at the end.
Pressable {
  id: root

  property string glyph
  property string title
  property string detail
  property bool on: false
  default property alias buttons: trailing.data

  radius: shell.skin.radius.item
  implicitHeight: Math.max(48, words.implicitHeight + shell.skin.space.m)
  height: implicitHeight
  activeFocusOnTab: true
  Accessible.name: title + (detail ? ", " + detail : "")

  Glyph {
    id: lead
    anchors { left: parent.left; leftMargin: shell.skin.space.m; verticalCenter: parent.verticalCenter }
    name: root.glyph
    color: root.on ? root.shell.theme.colors.accent : root.shell.theme.colors.foreground
  }
  Column {
    id: words
    anchors { left: lead.right; leftMargin: root.shell.skin.space.m; right: trailing.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
    Label { shell: root.shell; width: parent.width; text: root.title; font.bold: root.on; wrapMode: Text.Wrap; maximumLineCount: 2 }
    Label { shell: root.shell; width: parent.width; visible: text !== ""; text: root.detail; color: shell.theme.colors.muted; scaleBy: 0.85; wrapMode: Text.Wrap; maximumLineCount: 2 }
  }
  Row {
    id: trailing
    anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
    spacing: 4
  }
}
