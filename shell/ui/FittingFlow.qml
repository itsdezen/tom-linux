import QtQuick

// A Flow that says how wide it is on one line, which a Flow of a given width
// does not.
Flow {
  readonly property real natural: {
    var sum = 0
    for (var i = 0; i < children.length; i++) {
      if (children[i].visible && children[i].width > 0) sum += children[i].width + spacing
    }
    return Math.max(sum - spacing, 0)
  }
}
