import QtQuick
import "../ui"
import "../models/OptionModel.js" as Options

// The time zone of the system: its city, where that is, and the list of all.
Item {
  id: root

  required property var shell
  readonly property var region: shell.region
  readonly property var options: region.zones.map(Options.zone)

  implicitHeight: Math.max(words.implicitHeight, shell.skin.space.control) + shell.skin.space.m * 2
  height: implicitHeight
  Component.onCompleted: region.look()

  Column {
    id: words
    anchors { left: parent.left; leftMargin: shell.skin.space.l; right: button.left; rightMargin: shell.skin.space.m; verticalCenter: parent.verticalCenter }
    Label { shell: root.shell; width: parent.width; text: shell.i18n.t("shell.welcome.region_timezone", {}, "Time zone") }
    Label {
      objectName: "timezone-status"
      shell: root.shell
      width: parent.width
      text: root.region.zoneMessage || shell.i18n.t("shell.region.zone_note", {}, "For the clock and for apps.")
      color: root.region.zoneState === "problem" ? shell.theme.colors.red : shell.theme.colors.muted
      wrapMode: Text.Wrap
      scaleBy: 0.88
    }
  }
  OptionPicker {
    id: button
    objectName: "timezone"
    shell: root.shell
    anchors { right: parent.right; rightMargin: shell.skin.space.l; verticalCenter: parent.verticalCenter }
    enabled: root.region.zoneState !== "working"
    longest: 220
    title: shell.i18n.t("shell.welcome.region_timezone", {}, "Time zone")
    options: root.options
    value: root.region.zone
    prefix: "timezone="
    onChosen: function(value) { root.region.setZone(value) }
  }
}
