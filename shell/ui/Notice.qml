import QtQuick

// A sentence of explanation, or a problem and what to do about it.
Label {
  property bool problem: false

  visible: text !== ""
  color: problem ? shell.theme.colors.red : shell.theme.colors.muted
  wrapMode: Text.Wrap
  elide: Text.ElideNone
  scaleBy: 0.92
  Accessible.role: problem ? Accessible.AlertMessage : Accessible.StaticText
  Accessible.name: text
}
