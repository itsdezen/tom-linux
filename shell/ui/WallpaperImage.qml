import QtQuick

// Tom's default wallpaper. The light and dark variants follow
// the active theme mode; styles never change it. Desktop background, lock
// screen and style cards share these images.
Image {
  required property var shell

  readonly property string mode: shell.theme.mode === "light" ? "light" : "dark"
  readonly property string wallpaperPath: shell.config.tomPath + "/branding/wallpapers/tom-default-" + mode + ".png"
  source: "file://" + wallpaperPath.split("/").map(encodeURIComponent).join("/")
  fillMode: Image.PreserveAspectCrop
  asynchronous: true
  cache: true
}
