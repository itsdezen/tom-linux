import QtQuick
import Quickshell
import Quickshell.Wayland

// Asks for the password of an administrator, in the words of the program that
// needs it. It covers the screen, so no window can pass for it or type into it.
PanelWindow {
  id: root

  required property var shell
  readonly property var permission: shell.permission
  readonly property var flow: permission.flow

  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "tom-permission"
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  anchors { top: true; bottom: true; left: true; right: true }

  Dialog {
    id: dialog
    anchors.fill: parent
    focus: true
    shell: root.shell
    floating: true
    wide: 420
    name: "permission"
    glyph: "lock"
    title: shell.i18n.t("shell.ui.permission_needed", {}, "Permission needed")
    accept: shell.i18n.t("shell.ui.allow", {}, "Allow")
    ready: !!root.flow && root.flow.isResponseRequired
    focusCancel: false
    onCancelled: root.permission.cancel()
    onAccepted: {
      if (!ready) return
      root.permission.submit(field.text)
      field.text = ""
      field.revealed = false
      field.take()
    }

    Label {
      objectName: "permission-message"
      shell: root.shell
      width: parent.width
      text: root.flow ? root.flow.message : ""
      wrapMode: Text.Wrap
    }
    SecretField {
      id: field
      shell: root.shell
      width: parent.width
      name: "permission-password"
      secret: !(root.flow && root.flow.responseVisible)
      placeholder: root.permission.placeholder
      opacity: root.permission.checking ? 0.6 : 1
      Component.onCompleted: take()
      onAccepted: dialog.accepted()
    }
    Notice {
      objectName: "permission-hint"
      shell: root.shell
      width: parent.width
      text: root.permission.hint.text
      problem: root.permission.hint.problem
    }
  }
}
