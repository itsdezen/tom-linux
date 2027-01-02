import QtQuick
import Quickshell
import "../models/SkinModel.js" as Model

// How the desktop looks and where its parts are, as plain values: skin.radius,
// skin.material, skin.motion, skin.size, skin.window and skin.layout.
// Components read these fixed default values and never ask which style is
// active. A bar without a background has no material: its surface stays clear
// and no blur is asked for, while its popups still blur with the panel.
// Corner roles nest concentrically: outer - inset for inner surfaces, capped
// by height, with pills only for switches, sliders and status indicators.
Scope {
  id: root

  required property var config

  // Settings that are shown before they are saved, by key.
  property var previewed: ({})
  // Hyprland leaves this mark when the CPU draws the screen.
  readonly property bool plain: software.content !== ""
  readonly property var values: Model.resolve(file.content, previewed, plain)

  readonly property var radius: values.radius
  readonly property var material: values.material
  readonly property var motion: values.motion
  readonly property var window: values.window
  readonly property var size: values.size
  readonly property bool barBackground: values.source.effects.menu_bar_background !== false
  readonly property var space: Model.SPACE
  readonly property var shape: values.source.shape
  readonly property var effects: values.source.effects
  // Through text, so that a preview does not build the bar and dock again.
  readonly property string layoutText: JSON.stringify(values.layout)
  readonly property var layout: JSON.parse(layoutText)

  // A bar or switch with fully round ends, or a rectangle without roundness.
  function pill(height) { return radius.pill ? height / 2 : 0 }
  function icon(size) { return size * radius.icon }
  // The corners of something `distance` inside a shape.
  function inner(outer, distance) { return Math.max(0, outer - distance) }

  function preview(key, value) {
    var next = {}
    for (var name in previewed) next[name] = previewed[name]
    next[key] = value
    previewed = next
  }
  function endPreview() { previewed = {} }

  WatchedText {
    id: file
    path: root.config.stateHome + "/tom/current/style/skin.json"
    // The saved values are here now.
    onContentChanged: root.endPreview()
  }
  WatchedText {
    id: software
    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    readonly property string session: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || ""
    path: runtime && session ? runtime + "/hypr/" + session + "/tom-software-rendering" : ""
  }
  // Its directory may not have existed at first.
  Connections {
    target: root.config
    function onReady() { file.reread() }
  }
}
