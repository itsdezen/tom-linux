import QtQuick
import "../models/CalendarModel.js" as Model

// The date and one month. The arrows change the month; its name returns to
// today.
Column {
  id: root

  required property var shell
  readonly property date today: shell.clock.date
  readonly property int firstDay: root.shell.i18n.formats.firstDayOfWeek % 7
  property int offset: 0
  readonly property var shown: Model.shift(today.getFullYear(), today.getMonth(), offset)
  readonly property real cell: width / 7

  spacing: 2

  Item {
    width: parent.width
    height: 32
    PanelButton {
      objectName: "calendar-month"
      shell: root.shell
      anchors { left: parent.left; verticalCenter: parent.verticalCenter }
      idleColor: "transparent"
      bold: true
      label: root.shell.i18n.formats.standaloneMonthName(root.shown.month) + " " + root.shown.year
      Accessible.name: root.shell.i18n.t("shell.calendar.today", { month: label }, label + ", go to today")
      onClicked: root.offset = 0
    }
    Row {
      anchors { right: parent.right; verticalCenter: parent.verticalCenter }
      PanelButton { shell: root.shell; idleColor: "transparent"; glyph: "back"; Accessible.name: root.shell.i18n.t("shell.calendar.previous_month", {}, "Previous month"); onClicked: root.offset -= 1 }
      PanelButton { shell: root.shell; idleColor: "transparent"; glyph: "forward"; Accessible.name: root.shell.i18n.t("shell.calendar.next_month", {}, "Next month"); onClicked: root.offset += 1 }
    }
  }
  Row {
    Repeater {
      model: Model.weekdays(root.firstDay)
      Label { required property int modelData; shell: root.shell; width: root.cell; horizontalAlignment: Text.AlignHCenter; text: root.shell.i18n.formats.standaloneDayName(modelData, Locale.NarrowFormat); color: shell.theme.colors.muted; scaleBy: 0.8 }
    }
  }
  Repeater {
    model: Model.weeks(root.shown.year, root.shown.month, root.firstDay)
    Row {
      id: week
      required property var modelData
      Repeater {
        model: week.modelData
        Item {
          id: day
          required property var modelData
          readonly property bool current: Model.isSame(modelData, root.today)
          width: root.cell
          height: 30
          Rectangle { anchors.centerIn: parent; width: 28; height: 28; radius: height / 2; visible: day.current; color: root.shell.theme.colors.accent }
          Label {
            shell: root.shell
            anchors.centerIn: parent
            text: day.modelData.day
            font.bold: day.current
            color: day.current ? shell.theme.colors.accent_foreground : day.modelData.inside ? shell.theme.colors.foreground : shell.theme.colors.muted
            scaleBy: 0.9
          }
        }
      }
    }
  }
}
