import QtQuick

// A text field for a password or code, with a button that shows it.
Rectangle {
  id: root

  required property var shell
  property string placeholder
  property bool secret: true
  property bool revealed: false
  property alias text: input.text
  property alias name: input.objectName

  signal accepted()

  implicitHeight: shell.skin.space.row
  radius: shell.skin.radius.field
  color: Qt.alpha(shell.theme.colors.foreground, shell.theme.mode === "light" ? 0.06 : 0.08)
  border.width: input.activeFocus ? 1 : 0
  border.color: shell.theme.colors.accent

  function take() { input.forceActiveFocus() }

  TextInput {
    id: input
    anchors { left: parent.left; right: reveal.visible ? reveal.left : parent.right; leftMargin: root.shell.skin.space.m; rightMargin: root.shell.skin.space.s; verticalCenter: parent.verticalCenter }
    activeFocusOnTab: true
    clip: true
    echoMode: root.secret && !root.revealed ? TextInput.Password : TextInput.Normal
    inputMethodHints: root.secret ? Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase : Qt.ImhNone
    color: root.shell.theme.colors.foreground
    selectionColor: root.shell.theme.colors.selection
    selectedTextColor: root.shell.theme.colors.selection_foreground
    font.family: root.shell.theme.typography.ui_family
    font.pointSize: root.shell.theme.typography.ui_size
    onAccepted: root.accepted()
    Accessible.role: Accessible.EditableText
    Accessible.name: root.placeholder

    Label {
      shell: root.shell
      anchors.verticalCenter: parent.verticalCenter
      visible: input.text === ""
      text: root.placeholder
      color: root.shell.theme.colors.muted
    }
  }
  StatusButton {
    id: reveal
    shell: root.shell
    visible: root.secret
    anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
    height: 28
    glyph: "eye"
    tint: root.revealed ? shell.theme.colors.foreground : shell.theme.colors.muted
    activeFocusOnTab: true
    Accessible.role: Accessible.CheckBox
    Accessible.checked: root.revealed
    Accessible.name: root.shell.i18n.t("shell.ui.show_password", {}, "Show password")
    onClicked: root.revealed = !root.revealed
  }
}
