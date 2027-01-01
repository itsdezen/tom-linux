// Which app icons are a tile already, and how such a tile is laid over Tom's.
// Judged by the pixels alone, so every app is treated the same way: a tile is a
// shape about as wide as high that is large in its picture, fills nearly all of
// its square and has straight sides. Logos, circles and sheets of paper are not.

var SIDE = 64
// From a corner of a square to a round corner, along each side, per radius.
var CUT = 1 - Math.SQRT1_2
var MAX_ZOOM = 1.16

// Icons that Tom draws itself, as a glyph in the accent.
var SYSTEM = {
  "preferences-system": "settings", "tom-settings": "settings", "tom-help": "help",
  "tom-welcome": "tom", "tom": "tom", "tom-catalog": "store",
  "foot": "terminal", "org.gnome.Nautilus": "folder", "system-file-manager": "folder"
}

function glyph(icon) {
  var name = String(icon || "")
  return name.indexOf("glyph:") === 0 ? name.slice(6) : Object.prototype.hasOwnProperty.call(SYSTEM, name) ? SYSTEM[name] : ""
}

// data: the RGBA bytes of a picture of `side` x `side` pixels. Returns null while
// nothing is in it, else { tile, x, y, width, height, corner }: where the shape is,
// as shares of the picture, and how far its corners are cut, as a share of it.
// Shadows are too faint to count.
function measure(data, side) {
  function solid(x, y) { return data[(y * side + x) * 4 + 3] > 127 }
  var left = side, top = side, right = -1, bottom = -1, count = 0, drawn = false
  for (var y = 0; y < side; y++) {
    for (var x = 0; x < side; x++) {
      if (data[(y * side + x) * 4 + 3] > 0) drawn = true
      if (!solid(x, y)) continue
      count++
      left = Math.min(left, x); right = Math.max(right, x)
      top = Math.min(top, y); bottom = Math.max(bottom, y)
    }
  }
  if (!drawn) return null
  var width = right - left + 1, height = bottom - top + 1
  var none = { tile: false, x: 0, y: 0, width: 1, height: 1, corner: 0 }
  if (count === 0 || Math.max(width, height) < side * 0.6 || Math.min(width, height) < Math.max(width, height) * 0.92) return none
  if (count < width * height * 0.88) return none

  // The middle half of each side is straight, but for a pixel where a corner begins.
  function straight(length, at) {
    var from = Math.floor(length / 4), to = Math.ceil(length * 3 / 4), hits = 0
    for (var i = from; i < to; i++) if (at(i)) hits++
    return hits >= (to - from) * 0.95
  }
  var last = { x: right - 1, y: bottom - 1 }
  if (!straight(width, function(i) { return solid(left + i, top + 1) }) || !straight(width, function(i) { return solid(left + i, last.y) })
    || !straight(height, function(i) { return solid(left + 1, top + i) }) || !straight(height, function(i) { return solid(last.x, top + i) })) return none

  var cut = 0
  ;[[left, top, 1, 1], [right, top, -1, 1], [left, bottom, 1, -1], [right, bottom, -1, -1]].forEach(function(corner) {
    var steps = 0
    while (steps < width / 2 && !solid(corner[0] + corner[2] * steps, corner[1] + corner[3] * steps)) steps++
    cut = Math.max(cut, steps)
  })
  return { tile: true, x: left / side, y: top / side, width: width / side, height: height / side, corner: cut / Math.min(width, height) }
}

// How large the picture of a tile is, and where, to cover a tile of size 1 with
// corners of `radius`, so that neither its margin nor its own corners show.
function cover(art, radius) {
  var least = Math.min(art.width, art.height) - 1 / SIDE
  var corners = (0.5 - CUT * radius) / (0.5 - Math.min(art.corner, 0.2))
  var size = Math.min(Math.max(corners, 1), MAX_ZOOM) / least
  return { size: size, x: 0.5 - (art.x + art.width / 2) * size, y: 0.5 - (art.y + art.height / 2) * size }
}

if (typeof module !== "undefined") {
  module.exports = { SIDE: SIDE, SYSTEM: SYSTEM, glyph: glyph, measure: measure, cover: cover }
}
