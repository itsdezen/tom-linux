pragma Singleton
import QtQuick

QtObject {
  component Toplevel: QtObject {
    property string appId
    property string title
    property bool activated
    // Not in Quickshell: lets the test see the request.
    property bool closed
    function activate() { activated = true }
    function close() { closed = true }
  }
  readonly property Toplevel first: Toplevel { appId: "web"; title: "Page one"; activated: true }
  readonly property Toplevel second: Toplevel { appId: "web"; title: "Page two" }
  readonly property Toplevel unknown: Toplevel { appId: "no-entry"; title: "Unknown" }
  readonly property var toplevels: ({ values: [first, second, unknown] })
  property var activeToplevel: first
}
