import QtQuick
import "../ui"
import "../settings"

// Language and region through settings, the time zone of the system, and an offer
// to give the system the same language.
Column {
  id: root

  required property var shell

  spacing: shell.skin.space.l

  SettingGroup { shell: root.shell; width: parent.width; keys: ["language.locale", "language.format"] }
  Group {
    shell: root.shell
    width: parent.width
    ZoneRow { shell: root.shell; width: parent.width }
  }
  SystemLanguageRow { shell: root.shell; width: parent.width }
}
