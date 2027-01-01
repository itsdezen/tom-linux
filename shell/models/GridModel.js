// Moving through apps in pages of columns by rows. Pages lie side by side, so
// going right at the edge of one leads to the next.

function pages(count, perPage) {
  return Math.max(Math.ceil(count / Math.max(perPage, 1)), 1)
}

// The index a key leads to: "left", "right", "up", "down", "next-page" or
// "previous-page". The ends hold.
function move(index, count, columns, rows, key) {
  if (count === 0) return 0
  var perPage = columns * rows
  var page = Math.floor(index / perPage), last = pages(count, perPage) - 1
  var row = Math.floor(index % perPage / columns), column = index % columns
  function at(toPage, toRow, toColumn) {
    return Math.min(toPage * perPage + toRow * columns + toColumn, count - 1)
  }
  switch (key) {
  case "right":
    if (column < columns - 1 && index < count - 1) return index + 1
    return page < last ? at(page + 1, row, 0) : Math.min(index + 1, count - 1)
  case "left":
    if (column > 0) return index - 1
    return page > 0 ? at(page - 1, row, columns - 1) : Math.max(index - 1, 0)
  case "up": return row > 0 ? index - columns : index
  case "down": return row < rows - 1 && index - column + columns < count ? at(page, row + 1, column) : index
  case "next-page": return page < last ? at(page + 1, row, column) : count - 1
  case "previous-page": return page > 0 ? index - perPage : 0
  }
  return index
}

if (typeof module !== "undefined") {
  module.exports = { pages: pages, move: move }
}
