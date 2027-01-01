import QtQuick
import "../ui"
import "../settings"

// Layout, variant and Super position, with a field to try the keys in.
Column {
  id: root

  required property var shell
  readonly property bool swapped: position.items["keyboard.super-position"].value === "alt"
  readonly property int gap: shell.theme.geometry.spacing

  spacing: gap * 2

  SettingGroup { shell: root.shell; width: parent.width; keys: ["keyboard.layout", "keyboard.variant"] }
  TextEntry { shell: root.shell; width: parent.width; height: 36; placeholder: root.shell.i18n.t("shell.welcome.keyboard_placeholder", {}, "Type here to try it"); name: "try-typing" }
  SettingGroup { id: position; shell: root.shell; width: parent.width; keys: ["keyboard.super-position"] }

  // The bottom left of a PC keyboard.
  Row {
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: 6
    Accessible.role: Accessible.StaticText
    Accessible.name: root.shell.i18n.t("shell.welcome.keyboard_bottom_row", { order: root.swapped ? root.shell.i18n.t("shell.welcome.keyboard_order_alt_super", {}, "Alt, Super") : root.shell.i18n.t("shell.welcome.keyboard_order_super_alt", {}, "Super, Alt") }, "Bottom row from the left: Ctrl, " + (root.swapped ? "Alt, Super" : "Super, Alt") + ", space bar")
    Repeater {
      model: root.swapped ? ["Ctrl", "Alt", "Super", ""] : ["Ctrl", "Super", "Alt", ""]
      Rectangle {
        required property string modelData
        width: modelData === "" ? 200 : 64
        height: 40
        radius: root.shell.skin.radius.control
        color: modelData === "Super" ? root.shell.theme.colors.accent : root.shell.theme.colors.surface_raised
        border.width: 1
        border.color: root.shell.theme.colors.border
        Label {
          shell: root.shell
          anchors.centerIn: parent
          text: parent.modelData
          color: parent.modelData === "Super" ? shell.theme.colors.accent_foreground : shell.theme.colors.muted
        }
      }
    }
  }
}
