// Which transient surface is open. Only one is at a time, so opening search
// closes the menu. Every style has all of them, but the layout can join two: a
// launcher that is a list is search as well, and notifications can be a part of
// the Action Center.

// Pages of the Action Center that can be opened by name.
var PAGES = ["wifi", "bluetooth", "sound", "power"]
var SURFACES = ["menu", "launcher", "search", "action-center", "notification-center", "calendar", "confirm",
  "shortcuts", "emoji", "clipboard", "capture", "overview", "dock"]

function page(name) {
  return PAGES.indexOf(name) >= 0 ? name : ""
}

// The surface that shows `name`, or "" for an unknown one. layout: skin.layout.
function resolve(name, layout) {
  var wanted = page(name) ? "action-center" : String(name || "")
  if (wanted === "search" && layout.launcher === "list") return "launcher"
  if (wanted === "notification-center" && layout.notifications.center !== "panel") return "action-center"
  return SURFACES.indexOf(wanted) >= 0 ? wanted : ""
}

if (typeof module !== "undefined") {
  module.exports = { resolve: resolve, page: page }
}
