import QtQuick
import "../ui"
import "../settings"

// What Tom does and does not do, in three lines, and the language choice.
Column {
  id: root

  required property var shell
  spacing: shell.theme.geometry.spacing * 2

  Repeater {
    model: [
      { glyph: "user", text: shell.i18n.t("shell.welcome.hello_account", {}, "No account is needed, and nothing about you is sent anywhere.") },
      { glyph: "grid", text: shell.i18n.t("shell.welcome.hello_installed", {}, "Only what is installed appears. What you see is what is there.") },
      { glyph: "help", text: shell.i18n.t("shell.welcome.hello_help", {}, "Help is built in and works offline. This welcome can be opened again from it.") }
    ]
    Row {
      id: line
      required property var modelData
      anchors.horizontalCenter: parent.horizontalCenter
      spacing: 14
      Glyph { anchors.verticalCenter: parent.verticalCenter; name: line.modelData.glyph; size: 20; color: root.shell.theme.colors.accent }
      Label { shell: root.shell; width: Math.min(440, root.width - 34); text: line.modelData.text; wrapMode: Text.Wrap }
    }
  }
}
