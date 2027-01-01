import QtQuick

// An on/off switch. Like Slider, it shows `on` and only asks for changes.
Pressable {
  id: root

  property bool on: false

  implicitWidth: 44
  implicitHeight: 26
  radius: shell.skin.pill(height)
  activeFocusOnTab: true
  color: on ? shell.theme.colors.accent : shell.theme.colors.border
  border.width: activeFocus ? 2 : 0
  border.color: shell.theme.colors.accent
  Accessible.role: Accessible.CheckBox
  Accessible.checked: on

  Knob {
    shell: root.shell
    x: root.on ? parent.width - width - 3 : 3
    anchors.verticalCenter: parent.verticalCenter
    width: 20
    Behavior on x { NumberAnimation { duration: root.shell.skin.motion.fast } }
  }
}
