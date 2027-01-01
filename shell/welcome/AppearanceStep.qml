import QtQuick
import "../ui"
import "../settings"

// Light or dark and the accent color. Tom has one default desktop, so there
// is no style choice here.
Column {
  id: root

  required property var shell

  spacing: root.shell.theme.geometry.spacing * 2

  SettingGroup { shell: root.shell; width: parent.width; keys: ["appearance.mode", "appearance.accent"] }
}
