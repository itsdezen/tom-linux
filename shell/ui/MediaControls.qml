import QtQuick

// What is playing, with the usual three buttons.
Rectangle {
  id: root

  required property var shell
  readonly property var media: shell.media

  visible: media.available
  height: 60
  radius: shell.skin.radius.card
  color: Qt.alpha(shell.theme.colors.foreground, 0.06)

  Column {
    anchors { left: parent.left; leftMargin: 12; right: buttons.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
    Label { shell: root.shell; width: parent.width; text: root.media.title; font.bold: true; scaleBy: 0.95 }
    Label { shell: root.shell; width: parent.width; text: [root.media.artist, root.media.app].filter(function(part) { return part !== "" }).join(" \u2014 "); color: shell.theme.colors.muted; scaleBy: 0.85 }
  }
  Row {
    id: buttons
    anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
    spacing: root.shell.skin.space.xs
    PanelButton { shell: root.shell; enabled: root.media.canPrevious; glyph: "previous"; Accessible.name: root.shell.i18n.t("shell.media.previous_track", {}, "Previous track"); onClicked: root.media.previous() }
    PanelButton { shell: root.shell; enabled: root.media.canToggle; glyph: root.media.playing ? "pause" : "play"; Accessible.name: root.media.playing ? root.shell.i18n.t("shell.media.pause", {}, "Pause") : root.shell.i18n.t("shell.media.play", {}, "Play"); onClicked: root.media.toggle() }
    PanelButton { shell: root.shell; enabled: root.media.canNext; glyph: "next"; Accessible.name: root.shell.i18n.t("shell.media.next_track", {}, "Next track"); onClicked: root.media.next() }
  }
}
