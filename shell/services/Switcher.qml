import QtQuick
import Quickshell
import Quickshell.Hyprland
import "../models/WindowModel.js" as Model

// Going to another window with the keyboard. The compositor has the shortcut
// and reports each press, and the release of the key held with it; see
// config/hypr/actions.lua. A short press goes to the last window without
// showing anything.
Scope {
  id: root

  required property var windows
  required property var skin
  required property var surfaces

  readonly property string group: skin.layout.switcher.group
  property bool active: false
  property bool shown: false
  // See WindowModel.entries().
  property var entries: []
  property int index: 0
  // Which of the entry's windows.
  property int inner: 0
  readonly property var entry: entries[index] || null
  readonly property var target: entry ? entry.windows[Math.min(inner, entry.windows.length - 1)] : null

  function step(by) {
    if (!active) {
      entries = Model.entries(windows.recent(), group)
      if (entries.length === 0) return
      surfaces.close()
      active = true
      inner = 0
      // Away from the window in use, if there is one.
      var here = entries[0].windows.some(function(window) { return window.active })
      index = here ? Model.cycle(0, entries.length, by) : by > 0 ? 0 : entries.length - 1
      patience.restart()
    } else {
      index = Model.cycle(index, entries.length, by)
      inner = 0
    }
  }

  // Through the windows of the app.
  function stepInside(by) {
    if (entry) inner = Model.cycle(inner, entry.windows.length, by)
  }

  function choose(at) {
    index = at
    inner = 0
    finish()
  }

  function finish() {
    var window = target
    cancel()
    // The window gets the keyboard only once the switcher has let go of it.
    if (window) Qt.callLater(function() { windows.act("focus", window.handle) })
  }

  function cancel() {
    patience.stop()
    active = false
    shown = false
    entries = []
  }

  function closeWindow() { if (target) windows.act("close", target.handle) }
  function quitApp() { if (entry) entry.windows.forEach(function(window) { root.windows.act("close", window.handle) }) }

  // A window that is gone leaves the list.
  readonly property var open: windows.list
  onOpenChanged: {
    if (!active) return
    entries = Model.entries(windows.recent(), group)
    index = Math.min(index, Math.max(entries.length - 1, 0))
    if (entries.length === 0) cancel()
  }

  Timer { id: patience; interval: 120; onTriggered: root.shown = root.active }

  component Key: GlobalShortcut { appid: "tom" }
  Key { name: "switcher-next"; onPressed: root.step(1) }
  Key { name: "switcher-previous"; onPressed: root.step(-1) }
  Key { name: "switcher-inside"; onPressed: root.stepInside(1) }
  Key { name: "switcher-inside-previous"; onPressed: root.stepInside(-1) }
  Key { name: "switcher-done"; onPressed: if (root.active) root.finish() }
  Key { name: "switcher-cancel"; onPressed: root.cancel() }
  Key { name: "switcher-quit"; onPressed: root.quitApp() }
  Key { name: "switcher-close"; onPressed: root.closeWindow() }
}
