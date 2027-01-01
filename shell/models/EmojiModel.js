// The emoji picker: emoji/emojis.json is a list of { e: emoji, k: keywords }.
// The keywords are English.

function parse(text) {
  try {
    var list = JSON.parse(text)
    return Array.isArray(list) ? list.filter(function(item) { return item && item.e && item.k }) : []
  } catch (error) {
    return []
  }
}

// Every word must begin a word of the keywords; "cat" is not for "vacation".
function find(list, query) {
  var words = String(query || "").toLowerCase().split(/\s+/).filter(function(word) { return word })
  if (words.length === 0) return list
  return list.filter(function(item) {
    var keywords = " " + item.k.toLowerCase().replace(/[_:,-]/g, " ")
    return words.every(function(word) { return keywords.indexOf(" " + word) >= 0 })
  })
}

// What a screen reader says: the keywords, without repeated words.
function name(item) {
  return item.k.replace(/_/g, " ").split(/\s+/).filter(function(word, index, words) { return words.indexOf(word) === index }).join(" ")
}

// Where a step in a grid of `count` leads; steps past an end stay there.
function move(selected, step, count) {
  return Math.max(0, Math.min(count - 1, selected + step))
}

if (typeof module !== "undefined") {
  module.exports = { parse: parse, find: find, name: name, move: move }
}
