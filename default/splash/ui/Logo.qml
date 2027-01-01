import QtQuick

// Tom's lockup mark and lowercase wordmark, rendered by
// packages/tom-splash/render-assets.py in the theme accent color.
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
