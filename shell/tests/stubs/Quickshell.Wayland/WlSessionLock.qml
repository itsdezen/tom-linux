import QtQuick
import Quickshell

// `secure` follows a moment after `locked`, when the compositor confirms. Like
// Quickshell, it keeps one surface for each screen and follows changes.
QtObject {
  id: root
  property bool locked
  property bool secure
  default property Component surface
  property var windows: []
  readonly property var window: windows.length > 0 ? windows[0] : null
  // Not in Quickshell: a compositor that refuses to lock.
  property bool refuses

  function cover() {
    var screens = locked && surface ? Quickshell.screens : []
    var names = screens.map(function(screen) { return screen.name })
    var kept = windows.filter(function(window) { return names.indexOf(window.screen.name) >= 0 })
    var gone = windows.filter(function(window) { return kept.indexOf(window) < 0 })
    windows = kept.concat(screens.filter(function(screen) {
      return !kept.some(function(window) { return window.screen.name === screen.name })
    }).map(function(screen) { return surface.createObject(root, { screen: screen }) }))
    gone.forEach(function(window) { window.destroy() })
  }
  function update() {
    cover()
    if (locked) confirm.restart()
    else secure = false
  }
  onLockedChanged: update()
  Component.onCompleted: if (locked) update()
  readonly property Connections changes: Connections {
    target: Quickshell
    function onScreensChanged() { if (root.locked) root.cover() }
  }
  readonly property Timer confirm: Timer {
    interval: 40
    onTriggered: if (root.refuses) root.locked = false; else root.secure = root.locked
  }
}
