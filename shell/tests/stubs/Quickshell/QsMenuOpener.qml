import QtQuick
// Menus are plain objects here, with their rows in `rows`.
QtObject {
  property var menu
  readonly property var children: menu ? ({ values: menu.rows }) : null
}
