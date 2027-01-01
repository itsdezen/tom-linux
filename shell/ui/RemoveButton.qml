import QtQuick

// Forgets something for good, so it asks once more in its own place.
PanelButton {
  id: root

  // What is removed, and the word for it (the caller localizes `verb` or
  // leaves it empty for the default Forget).
  property string what
  property string verb: ""
  property bool asking: false
  readonly property bool here: hovered || activeFocus
  readonly property string effectiveVerb: root.verb !== "" ? root.verb : root.shell.i18n.t("shell.ui.forget", {}, "Forget")

  signal confirmed()

  glyph: asking ? "" : "trash"
  label: asking ? effectiveVerb + "?" : ""
  tint: asking ? shell.theme.colors.red : shell.theme.colors.muted
  Accessible.name: effectiveVerb + " " + what + (asking ? root.shell.i18n.t("shell.ui.press_again_confirm", {}, "? Press again to confirm") : "")
  onClicked: if (asking) confirmed(); else asking = true
  onHereChanged: if (!here) asking = false
}
