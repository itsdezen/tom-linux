import QtQuick
import "../ui"

// A pointer to something elsewhere: a page, a shell surface, Help, the welcome,
// the catalog, or a command to copy. Without any of them it is a plain statement of what is missing.
Item {
  id: root

  required property var shell
  required property var link
  property bool divided: false

  implicitHeight: Math.max(words.implicitHeight, 32) + shell.skin.space.m * 2
  height: implicitHeight

  function follow() {
    if (link.page) shell.settings.open(link.page)
    else if (link.surface) shell.surfaces.open(link.surface, null)
    else if (link.help) shell.help.open(link.help)
    else if (link.catalog) shell.catalog.open("")
    else if (link.modules) shell.catalog.openModules(typeof link.modules === "string" ? link.modules : "")
    else if (link.welcome) shell.welcome.open()
    else if (link.copy) shell.settings.copy(link.copy)
  }

  Rectangle {
    visible: root.divided
    x: shell.skin.space.l
    width: parent.width - shell.skin.space.l * 2
    height: 1
    color: root.shell.theme.colors.border
  }
  Column {
    id: words
    anchors { left: parent.left; leftMargin: shell.skin.space.l; right: button.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
    Label { shell: root.shell; width: parent.width; text: root.link.title }
    Label { shell: root.shell; width: parent.width; text: root.link.detail; color: shell.theme.colors.muted; wrapMode: Text.Wrap; scaleBy: 0.88 }
  }
  StatusButton {
    id: button
    shell: root.shell
    anchors { right: parent.right; rightMargin: shell.skin.space.l; verticalCenter: parent.verticalCenter }
    height: shell.skin.space.control
    padding: shell.skin.space.m
    visible: !!(root.link.page || root.link.surface || root.link.help || root.link.catalog || root.link.modules || root.link.welcome || root.link.copy)
    idleColor: Qt.alpha(shell.theme.colors.foreground, 0.08)
    label: root.link.copy ? root.shell.i18n.t("shell.common.copy_command", {}, "Copy command") : root.shell.i18n.t("shell.common.open", {}, "Open")
    activeFocusOnTab: true
    Accessible.name: label + ", " + root.link.title
    onClicked: root.follow()
  }
}
