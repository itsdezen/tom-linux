import QtQuick
import "../models/SurfaceModel.js" as SurfaceModel

// Which transient surface is open, and on which screen. A null screen lets
// the compositor use the focused one, which is right for keyboard shortcuts.
QtObject {
  required property var skin
  property string current: ""
  property var screen: null
  // Where across the screen the item that opened it is, or -1.
  property real at: -1
  // The page of the Action Center, "" for its first one, and whether the first
  // one is where it was opened from.
  property string page: ""
  property bool nested: false
  // The action waiting for an answer while "confirm" is open.
  property var question: null

  // Another layout may show the open surface as a part of another one.
  readonly property string layoutText: skin.layoutText
  onLayoutTextChanged: close()

  // The surface that shows what was asked for, or "".
  function target(name) { return SurfaceModel.resolve(name, skin.layout) }

  // Returns the surface that opened, or "" for an unknown name.
  function open(name, onScreen, place) {
    var surface = target(name)
    if (!surface) return ""
    var wanted = SurfaceModel.page(name)
    nested = wanted !== "" && current === surface && page === ""
    at = place === undefined ? nested ? at : -1 : place
    screen = onScreen || (nested ? screen : null)
    page = wanted
    current = surface
    return surface
  }

  function toggle(name, onScreen, place) {
    if (current && page === SurfaceModel.page(name) && current === target(name)) {
      close()
      return ""
    }
    return open(name, onScreen, place)
  }

  // Back to the first page, or close if there is nothing to go back to.
  function back() {
    if (nested) open("action-center", screen)
    else close()
  }

  function close() {
    current = ""
    page = ""
    nested = false
    question = null
  }
}
