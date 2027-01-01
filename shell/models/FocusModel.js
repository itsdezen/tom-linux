// Which control an arrow key leads to. Controls are rectangles
// { x, y, width, height } in one coordinate system.

function center(rect) {
  return { x: rect.x + rect.width / 2, y: rect.y + rect.height / 2 }
}

// Keep a list position within its entries; -1 when the list is empty.
function clamp(index, count) {
  if (count <= 0) return -1
  return Math.min(Math.max(index, 0), count - 1)
}

// Move one list position, clamped at the edges unless `wrap` is set.
function step(index, delta, count, wrap) {
  if (count <= 0) return -1
  var next = index + delta
  if (wrap) return ((next % count) + count) % count
  return clamp(next, count)
}

// Escape in a layered surface: clear typed text first, then go back from a
// submenu or page, and only then close the whole surface.
function escape(hasText, nested) {
  if (hasText) return "clear"
  if (nested) return "back"
  return "close"
}

function overlap(from, to, start, size) {
  return Math.min(from[start] + from[size], to[start] + to[size]) - Math.max(from[start], to[start]) > 0
}

function inside(rect, other) {
  return rect !== other && rect.x >= other.x && rect.y >= other.y
    && rect.x + rect.width <= other.x + other.width && rect.y + rect.height <= other.y + other.height
}

// The index of the nearest control in a direction ("up", "down", "left" or
// "right"), or `current` if there is none. Left and right stay in the row; up
// and down go to the nearest row and there to the nearest control, but not to a
// button inside another control: that is one step to the side.
function next(rects, current, direction) {
  if (current < 0 || current >= rects.length) return rects.length ? 0 : -1
  var from = rects[current], here = center(from)
  var vertical = direction === "up" || direction === "down"
  var sign = direction === "down" || direction === "right" ? 1 : -1
  var best = current, bestScore = Infinity
  rects.forEach(function(rect, index) {
    if (index === current) return
    var there = center(rect)
    var along = sign * (vertical ? there.y - here.y : there.x - here.x)
    var across = Math.abs(vertical ? there.x - here.x : there.y - here.y)
    if (along <= 1) return
    if (vertical && rects.some(function(other) { return inside(rect, other) })) return
    if (vertical ? overlap(from, rect, "y", "height") : !overlap(from, rect, "y", "height")) return
    var score = vertical ? along * 1000 + across : along
    if (score < bestScore) {
      best = index
      bestScore = score
    }
  })
  return best
}

if (typeof module !== "undefined") {
  module.exports = { next: next, clamp: clamp, step: step, escape: escape }
}
