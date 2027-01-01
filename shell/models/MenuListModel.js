// Moving through the rows of a menu. Entries are { id, title, glyph, shortcut,
// checked, enabled, danger, children, opens, separator, heading }; separators,
// headings and disabled entries are passed over.

function selectable(entry) {
  return !!entry && !entry.separator && !entry.heading && entry.enabled !== false
}

// Whether a row leads to more rows instead of doing something.
function leads(entry) {
  return selectable(entry) && (!!entry.children || !!entry.opens)
}

// The nearest selectable index at or after `index` in a direction, or -1.
function seek(entries, index, direction) {
  for (var i = index; i >= 0 && i < entries.length; i += direction) if (selectable(entries[i])) return i
  return -1
}

function first(entries) { return seek(entries, 0, 1) }
function last(entries) { return seek(entries, entries.length - 1, -1) }

// One step up or down; the ends hold.
function step(entries, index, delta) {
  var next = seek(entries, index + delta, delta < 0 ? -1 : 1)
  return next >= 0 ? next : keep(entries, index)
}

// Where the selection stays after the entries changed.
function keep(entries, index) {
  var at = Math.min(Math.max(index, 0), entries.length - 1)
  var next = seek(entries, at, 1)
  return next >= 0 ? next : seek(entries, at, -1)
}

// The entry that typing leads to: the next one for a first letter, else the
// first from here on that starts with what was typed. -1 without one.
function typed(entries, index, text) {
  var wanted = String(text).toLowerCase()
  if (!wanted) return -1
  for (var i = 0; i < entries.length; i++) {
    var at = (index + (wanted.length === 1 ? 1 : 0) + i) % entries.length
    if (selectable(entries[at]) && String(entries[at].title).toLowerCase().indexOf(wanted) === 0) return at
  }
  return -1
}

if (typeof module !== "undefined") {
  module.exports = { selectable: selectable, leads: leads, first: first, last: last, step: step, keep: keep, typed: typed }
}
