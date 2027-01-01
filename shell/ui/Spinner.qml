import QtQuick

// Something goes on and nobody knows for how long. It stands still where motion
// is not wanted; the text beside it says the same.
Glyph {
  id: root

  required property var shell

  name: "reset"
  RotationAnimation on rotation {
    running: root.visible && root.shell.skin.effects.motion === "full"
    from: 0
    to: -360
    duration: Math.max(root.shell.skin.motion.slow * 5, 1)
    loops: Animation.Infinite
  }
}
