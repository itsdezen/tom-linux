// The shell's translations without Quickshell: parsing the plain catalogs,
// reading the language setting from a plain file, merging the shell catalog
// over the core catalog with English fallback, formatting named placeholders
// in one pass, and validating catalogs. Nothing here touches the network.

var BASE = "en"
var LOCALES = [
  { id: "en", name: "English" },
  { id: "vi", name: "Tiếng Việt" }
]
var PLACEHOLDER = /\{([A-Za-z_][A-Za-z0-9_]*)\}/g

function parse(text) {
  try {
    var value = JSON.parse(String(text || ""))
    return value && typeof value === "object" && !Array.isArray(value) && value.strings
      && typeof value.strings === "object" && !Array.isArray(value.strings) ? value : null
  } catch (error) {
    return null
  }
}

// The strings of one catalog; an unreadable or malformed file is empty, so
// every lookup falls back to English instead of breaking the desktop.
function stringsOf(text) {
  var data = parse(text)
  return data ? data.strings : {}
}

function locales() { return LOCALES.map(function(item) { return item.id }) }

function normalizeLocale(value) {
  var raw = String(value || "").trim()
  if (!raw) return ""
  raw = raw.split(".", 1)[0].split("@", 1)[0].replace(/_/g, "-")
  return raw.toLowerCase()
}

// The "key = value" file the settings engine writes. The last line with the
// key wins, and " #..." starts a comment.
function confValue(text, name) {
  var lines = String(text || "").split("\n")
  var found = ""
  for (var i = 0; i < lines.length; i++) {
    var match = /^\s*([A-Za-z0-9_.-]+)\s*=\s*(.*)$/.exec(lines[i])
    if (!match || match[1] !== name) continue
    var value = match[2].replace(/\s+#.*$/, "").replace(/\s+$/, "")
    found = value
  }
  return found
}

// The language chosen in language.conf (or an explicit locale). Missing,
// malformed or unknown values fall back to English; a regional value such as
// vi_VN maps to its language when that catalog exists.
function localeFrom(text, locales) {
  var available = locales || LOCALES.map(function(item) { return item.id })
  var chosen = confValue(text, "language")
  var normalized = normalizeLocale(chosen)
  if (!normalized) return BASE
  if (available.indexOf(normalized) >= 0) return normalized
  var language = normalized.split("-", 1)[0]
  return available.indexOf(language) >= 0 ? language : BASE
}

// The locale that dates follow: the chosen region, else the chosen language
// itself. Without either there is nothing to say, and the session decides.
// "Thứ 2 5" would read as one number: a day name that ends in a digit is set
// apart from the date.
function dateFormat(format, dayName) {
  return /\d$/.test(dayName) ? format.replace(/(d{3,4}) (?=d)/, "$1, ") : format
}

function formatsFrom(text) {
  return (confValue(text, "locale") || confValue(text, "language")).replace(/\..*$/, "")
}

// Merge the base and localized catalogs: shell keys and core keys together,
// English fallback per key. A localized key that English does not have is
// ignored, so a typo in a translation can never invent a new key.
function merge(coreEn, coreLocale, shellEn, shellLocale) {
  var result = {}
  var baseTiers = [stringsOf(coreEn), stringsOf(shellEn)]
  var localeTiers = [stringsOf(coreLocale), stringsOf(shellLocale)]
  var key, i
  for (i = 0; i < baseTiers.length; i++) {
    for (key in baseTiers[i]) {
      if (Object.prototype.hasOwnProperty.call(baseTiers[i], key) && typeof baseTiers[i][key] === "string") {
        result[key] = baseTiers[i][key]
      }
    }
  }
  for (i = 0; i < localeTiers.length; i++) {
    for (key in localeTiers[i]) {
      if (Object.prototype.hasOwnProperty.call(result, key) && typeof localeTiers[i][key] === "string" && localeTiers[i][key] !== "") {
        result[key] = localeTiers[i][key]
      }
    }
  }
  return result
}

// Single-pass formatting: inserted values are never parsed again. A placeholder
// without a value stays as written, which lets Help keep shortcut references
// such as {shell.search} for its own second pass.
function format(template, values) {
  var map = values || {}
  return String(template).replace(PLACEHOLDER, function(all, name) {
    return Object.prototype.hasOwnProperty.call(map, name) ? String(map[name]) : all
  })
}

function translate(strings, key, values, fallback) {
  var map = strings || {}
  var text = Object.prototype.hasOwnProperty.call(map, key) && typeof map[key] === "string"
    ? map[key] : (typeof fallback === "string" ? fallback : key)
  return format(text, values)
}

function missingTranslations(baseText, localeText, options) {
  var base = stringsOf(baseText), locale = stringsOf(localeText)
  var prefix = options && options.prefix
  var missing = []
  Object.keys(base).sort().forEach(function(key) {
    if (prefix && key.indexOf(prefix) !== 0) return
    if (!Object.prototype.hasOwnProperty.call(locale, key) || !locale[key]) missing.push(key)
  })
  return missing
}

function placeholders(template) {
  var found = {}, match
  PLACEHOLDER.lastIndex = 0
  while ((match = PLACEHOLDER.exec(String(template))) !== null) found[match[1]] = true
  PLACEHOLDER.lastIndex = 0
  return Object.keys(found).sort()
}

if (typeof module !== "undefined") {
  module.exports = {
    BASE: BASE, LOCALES: LOCALES,
    parse: parse, stringsOf: stringsOf, locales: locales,
    normalizeLocale: normalizeLocale, confValue: confValue, localeFrom: localeFrom, formatsFrom: formatsFrom, dateFormat: dateFormat,
    merge: merge, format: format, translate: translate, missingTranslations: missingTranslations, placeholders: placeholders
  }
}
