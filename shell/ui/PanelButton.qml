import QtQuick

// A labelled button inside a panel. Unlike the ones in bars it can be reached
// with the keyboard.
StatusButton {
  property bool primary: false
  property bool danger: false

  padding: label ? shell.skin.space.l : shell.skin.space.s
  implicitHeight: shell.skin.space.control
  height: implicitHeight
  activeFocusOnTab: true
  opacity: enabled ? 1 : 0.5
  idleColor: primary ? shell.theme.colors.accent : danger ? Qt.alpha(shell.theme.colors.red, 0.14) : Qt.alpha(shell.theme.colors.foreground, 0.08)
  border.color: primary ? shell.theme.colors.foreground : shell.theme.colors.accent
  // Red on a red wash is hard to read, so its text leans towards the foreground.
  tint: danger ? Qt.tint(shell.theme.colors.red, Qt.alpha(shell.theme.colors.foreground, 0.25)) : primary ? shell.theme.colors.accent_foreground : shell.theme.colors.foreground
}
