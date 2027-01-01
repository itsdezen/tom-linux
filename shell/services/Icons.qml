import QtQuick
import Quickshell

// What ui/IconProbe.qml found out about the pictures of app icons, by address,
// so that each is looked at once. See models/IconModel.js.
Scope {
  id: root

  property var known: ({})

  function remember(source, art) {
    if (known[source]) return
    var next = {}
    for (var name in known) next[name] = known[name]
    next[source] = art
    known = next
  }
}
