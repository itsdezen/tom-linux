// Long lists to choose from: languages, regions, keyboard layouts, time zones and
// the sizes of a display. An option is { value, label } and may have `detail`, a
// second name; `group`, the heading it is under; and `heading`, its words.

// The options that have every typed word in one of their names. Those whose name
// starts with it come first; otherwise the order stays.
function find(options, query, fold) {
  var plain = function(text) { return fold(String(text === undefined || text === null ? "" : text)).replace(/[_/]+/g, " ") }
  var words = plain(query).split(/\s+/).filter(function(word) { return word !== "" })
  if (words.length === 0) return options
  var first = [], other = []
  options.forEach(function(option) {
    var label = plain(option.label), all = [label, plain(option.detail), plain(option.value), plain(option.heading)].join(" ")
    if (!words.every(function(word) { return all.indexOf(word) >= 0 })) return
    if (label.indexOf(words[0]) === 0) first.push(option)
    else other.push(option)
  })
  return first.concat(other)
}

function place(options, value) {
  for (var i = 0; i < options.length; i++) if (options[i].value === value) return i
  return -1
}

// The options of `group` in front of the others.
function lead(options, group) {
  var mine = function(option) { return option.group === group }
  return options.filter(mine).concat(options.filter(function(option) { return !mine(option) }))
}

// "Asia/Ho_Chi_Minh" as a name to read: its city, and where that is.
function zone(id) {
  var parts = String(id).split("/")
  var city = parts.pop().replace(/_/g, " ")
  return { value: id, label: city, detail: parts.join(", ").replace(/_/g, " ") }
}

if (typeof module !== "undefined") module.exports = { find: find, place: place, lead: lead, zone: zone }
