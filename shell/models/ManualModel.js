// The user manual (docs/manual.md) without Quickshell: Markdown into chapters
// and blocks that Help draws itself. It knows the Markdown the manual uses:
// headings, paragraphs, lists, quotes, tables, fenced code, and inline code,
// bold text and links. Pictures and HTML are never passed on, so that showing
// the manual cannot load anything.

// The anchor of a heading, as in links between the documents.
function slug(title) {
  return plain(title).trim().toLowerCase().replace(/[^\w\s-]/g, "").replace(/\s+/g, "-")
}

// Inline Markdown as pieces { kind: "text"|"code"|"bold"|"link", text, target }.
// Only links inside the manual keep their target; others lead out of Help.
function pieces(text) {
  var found = [], rest = String(text || ""), match
  var inline = /`([^`]+)`|!\[[^\]]*\]\([^)]*\)|\[([^\]]+)\]\(([^)\s]*)\)|\*\*([^*]+)\*\*/
  while ((match = inline.exec(rest))) {
    if (match.index > 0) found.push({ kind: "text", text: rest.slice(0, match.index) })
    if (match[1] !== undefined) found.push({ kind: "code", text: match[1] })
    else if (match[2] !== undefined) {
      var inside = match[3].charAt(0) === "#"
      found.push({ kind: inside ? "link" : "text", text: match[2].replace(/`/g, ""), target: inside ? match[3].slice(1) : "" })
    } else if (match[4] !== undefined) found.push({ kind: "bold", text: match[4].replace(/`/g, "") })
    rest = rest.slice(match.index + match[0].length)
  }
  if (rest) found.push({ kind: "text", text: rest })
  return found
}

function plain(text) {
  return pieces(text).map(function(piece) { return piece.text }).join("")
}

function escaped(text) {
  return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;")
}

// Rich text for one line. `look` is { mono, link }: a font family and a color.
function rich(text, look) {
  return pieces(text).map(function(piece) {
    var words = escaped(piece.text)
    if (piece.kind === "code") return "<span style=\"font-family:'" + escaped(look.mono) + "'\">" + words + "</span>"
    if (piece.kind === "bold") return "<b>" + words + "</b>"
    if (piece.kind === "link") return "<a href=\"#" + escaped(piece.target) + "\" style=\"color:" + escaped(look.link) + "\">" + words + "</a>"
    return words
  }).join("")
}

// The cells of a table line; "\|" is a bar inside a cell.
function cells(line) {
  return line.trim().replace(/\\\|/g, "\u0000").replace(/^\|/, "").replace(/\|$/, "").split("|").map(function(cell) {
    return cell.trim().replace(/\u0000/g, "|")
  })
}

// Blocks: { kind: "text"|"quote", text }, { kind: "item", marker, depth, text },
// { kind: "code", text }, { kind: "table", head, rows }, { kind: "heading", id, text }.
function blocks(lines) {
  var found = [], open = null
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i], match
    if ((match = /^\s*```/.exec(line))) {
      var code = []
      while (++i < lines.length && !/^\s*```/.test(lines[i])) code.push(lines[i])
      found.push({ kind: "code", text: code.join("\n") })
      open = null
    } else if (!line.trim()) {
      open = null
    } else if ((match = /^#{3,6}\s+(.+?)\s*$/.exec(line))) {
      found.push({ kind: "heading", id: slug(match[1]), text: plain(match[1]) })
      open = null
    } else if (/^\s*\|/.test(line) && /^\s*\|[\s:|-]+$/.test(lines[i + 1] || "")) {
      var table = { kind: "table", head: cells(line), rows: [] }
      for (i += 2; i < lines.length && /^\s*\|/.test(lines[i]); i++) table.rows.push(cells(lines[i]))
      i--
      found.push(table)
      open = null
    } else if ((match = /^(\s*)([-*]|\d+\.)\s+(.*)$/.exec(line))) {
      open = { kind: "item", marker: /\d/.test(match[2]) ? match[2] : "\u2022", depth: Math.floor(match[1].length / 2), text: match[3] }
      found.push(open)
    } else if ((match = /^>\s?(.*)$/.exec(line))) {
      if (open && open.kind === "quote") open.text += " " + match[1]
      else found.push(open = { kind: "quote", text: match[1] })
    } else if (open) {
      open.text += " " + line.trim()
    } else {
      found.push(open = { kind: "text", text: line.trim() })
    }
  }
  return found
}

// { title, intro, chapters: [{ id, title, blocks }] }, or null if this is not a
// manual: an empty, missing or damaged file has no chapters.
function parse(text) {
  var title = "", intro = [], chapters = [], fenced = false
  String(text || "").split(/\r?\n/).forEach(function(line) {
    if (/^\s*```/.test(line)) fenced = !fenced
    var match = fenced ? null : /^(#{1,2})\s+(.+?)\s*$/.exec(line)
    if (match && match[1] === "#") title = title || plain(match[2])
    else if (match) chapters.push({ id: slug(match[2]), title: plain(match[2]), lines: [] })
    else (chapters.length ? chapters[chapters.length - 1].lines : intro).push(line)
  })
  if (!chapters.length) return null
  return { title: title, intro: blocks(intro), chapters: chapters.map(function(chapter) {
    return { id: chapter.id, title: chapter.title, blocks: blocks(chapter.lines) }
  }) }
}

// Where an anchor is: the position of its chapter, or -1 for the contents.
function chapterOf(manual, anchor) {
  if (!manual || !anchor) return -1
  return manual.chapters.findIndex(function(chapter) {
    return chapter.id === anchor || chapter.blocks.some(function(block) { return block.kind === "heading" && block.id === anchor })
  })
}

if (typeof module !== "undefined") {
  module.exports = { slug: slug, pieces: pieces, plain: plain, rich: rich, parse: parse, chapterOf: chapterOf }
}
