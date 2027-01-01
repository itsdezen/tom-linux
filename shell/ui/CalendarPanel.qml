import QtQuick

// What the clock opens where the notifications are in the Action Center: the
// month, and what is playing.
PanelScroller {
  id: root

  Component.onCompleted: focusFirst()

  Calendar { shell: root.shell; width: parent.width }
  MediaControls { shell: root.shell; width: parent.width }
}
