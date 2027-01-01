import QtQuick

// What the clock opens where a style keeps it apart from the Action Center: the
// calendar and the notifications.
PanelScroller {
  id: root

  Component.onCompleted: focusFirst()

  Calendar { shell: root.shell; width: parent.width }
  NotificationList { shell: root.shell; width: parent.width; quietSwitch: true }
}
