// The clipboard history as `cliphist list` prints it: "<id><tab><preview>",
// newest first. A picture is "[[ binary data 12 KiB png 640x480 ]]".

function parse(text) {
  return String(text || "").split("\n").map(function(line) {
    var tab = line.indexOf("\t")
    if (tab < 1) return null
    var preview = line.slice(tab + 1)
    var picture = /^\[\[ binary data .* (\d+)x(\d+) \]\]$/.exec(preview)
    return { id: line.slice(0, tab), text: preview, size: picture ? picture[1] + " \u00d7 " + picture[2] : "" }
  }).filter(function(row) { return row !== null })
}

function find(rows, query) {
  var wanted = String(query || "").trim().toLowerCase()
  return wanted ? rows.filter(function(row) { return row.text.toLowerCase().indexOf(wanted) >= 0 }) : rows
}

if (typeof module !== "undefined") {
  module.exports = { parse: parse, find: find }
}
