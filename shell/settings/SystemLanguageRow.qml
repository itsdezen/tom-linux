import QtQuick
import "../ui"

// Gives the chosen language and region to the system and its apps, which needs
// a password. It is there only while the system has others.
Rectangle {
  id: root

  required property var shell
  readonly property var region: shell.region

  objectName: "system-language"
  visible: region.pending || region.localeState !== "idle"
  height: visible ? Math.max(words.implicitHeight, shell.skin.space.control) + shell.skin.space.m * 2 : 0
  radius: shell.skin.radius.card
  color: shell.theme.colors.surface
  border.width: shell.theme.geometry.border_width
  border.color: region.localeState === "problem" ? shell.theme.colors.red : shell.theme.colors.border

  Column {
    id: words
    anchors { left: parent.left; leftMargin: shell.skin.space.l; right: button.visible ? button.left : parent.right; rightMargin: shell.skin.space.m; verticalCenter: parent.verticalCenter }
    Label { shell: root.shell; width: parent.width; text: shell.i18n.t("shell.region.system_title", {}, "Apps and the system") }
    Label {
      objectName: "system-language-status"
      shell: root.shell
      width: parent.width
      text: root.region.localeMessage || shell.i18n.t("shell.region.system_note", {}, "They still use the language and formats from before.")
      color: root.region.localeState === "problem" ? shell.theme.colors.red : shell.theme.colors.muted
      wrapMode: Text.Wrap
      elide: Text.ElideNone
      scaleBy: 0.88
    }
  }
  PanelButton {
    id: button
    objectName: "system-language-apply"
    shell: root.shell
    anchors { right: parent.right; rightMargin: shell.skin.space.l; verticalCenter: parent.verticalCenter }
    visible: root.region.pending
    enabled: root.region.localeState !== "working"
    label: shell.i18n.t("shell.region.system_apply", {}, "Change them, too")
    onClicked: root.region.useEverywhere()
  }
}
