import QtQuick
import Quickshell
import Quickshell.Io

// The theme's colors for the boot splash, generated from
// themes/tom-dark/theme.json by packages/tom-splash/render-assets.py and
// written to /run/tom-splash/colors. Anything but a known key with a
// #rrggbb value is ignored.
// /usr/share/tom/default/splash/LICENSE.MIT).
Scope {
  id: root

  required property string path

  readonly property var colors: {
    // BEGIN generated theme colors
    const result = {
      background: "#191b1f",
      foreground: "#d9dde3",
      muted: "#8e959f",
      accent: "#5b9bff",
      error: "#e5776f"
    }
    // END generated theme colors
    for (const line of file.text().split("\n")) {
      const match = /^(background|foreground|muted|accent|error)=(#[0-9a-fA-F]{6})$/.exec(line.trim())
      if (match) result[match[1]] = match[2]
    }
    return result
  }

  FileView {
    id: file
    path: root.path
    blockLoading: true
    printErrors: false
  }
}
