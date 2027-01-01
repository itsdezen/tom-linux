import QtQuick
import "../settings"

// Where everything is from now on.
Group {
  id: root

  readonly property var links: [
    { title: shell.i18n.t("shell.welcome.finish_help_title", {}, "Help"), detail: shell.i18n.t("shell.welcome.finish_help_detail", {}, "How things work, and what to do when they do not. In the Tom menu."), help: "start" },
    { title: shell.i18n.t("shell.welcome.finish_settings_title", {}, "Settings"), detail: shell.i18n.t("shell.welcome.finish_settings_detail", {}, "Everything you chose here, and more."), page: "appearance" },
    { title: shell.i18n.t("shell.welcome.finish_shortcuts_title", {}, "Keyboard shortcuts"), detail: shell.i18n.t("shell.welcome.finish_shortcuts_detail", {}, "The list with your own keys."), surface: "shortcuts" }
  ]
  Repeater {
    model: root.links
    LinkRow {
      required property var modelData
      required property int index
      shell: root.shell
      width: root.width
      link: modelData
      divided: index > 0
    }
  }
}
