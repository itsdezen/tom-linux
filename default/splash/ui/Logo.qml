import QtQuick

// Tom's mark alone, rendered by packages/tom-splash/render-assets.py in the
// neutral boot palette (white on black).
// /usr/share/tom/default/splash/LICENSE.MIT); the artwork is Tom's own.
Image {
  id: logo

  property color color

  objectName: "splash-logo"
  source: "file:///usr/lib/tom-splash/logo-accent.png"
  fillMode: Image.PreserveAspectFit
  smooth: true
  cache: false
}
