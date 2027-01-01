// The shell's translations without Quickshell: parsing the plain catalogs,
// reading the language setting from a plain file, merging the shell catalog
// over the core catalog with English fallback, formatting named placeholders
// in one pass, and validating catalogs. Nothing here touches the network.

var BASE = "en"
var LANGUAGE = /^[a-z]{2,3}(-[a-z0-9]+)*$/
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

// Available shell catalogs come from the shipped manifest, not a hardcoded
// pair of languages. Any other valid locale still resolves and falls back to
// English per key when its catalog file is absent.
function catalogLocales(text) {
  var value = null
  try { value = JSON.parse(String(text || "")) } catch (error) {}
  var items = value && Array.isArray(value.locales) ? value.locales : []
  var ids = items.map(function(item) { return typeof item === "string" ? item : item && item.id })
    .filter(function(id) { return typeof id === "string" && LANGUAGE.test(id) })
  return ids.length > 0 && ids.indexOf(BASE) < 0 ? [BASE].concat(ids) : ids.length > 0 ? ids : [BASE]
}

function locales(text) { return catalogLocales(text) }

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
function localeFrom(text, available) {
  var chosen = String(confValue(text, "language") || "").trim()
  var normalized = normalizeLocale(chosen)
  if (!normalized || !LANGUAGE.test(normalized)) return BASE
  var language = normalized.split("-", 1)[0]
  // A full POSIX locale such as vi_VN.UTF-8 names its language, not a language
  // choice with a region suffix.
  if (chosen.indexOf("_") >= 0 || chosen.indexOf(".") >= 0) return language
  var list = Array.isArray(available) ? available : null
  if (!list || list.indexOf(normalized) >= 0) return normalized
  if (list.indexOf(language) >= 0) return language
  return normalized
}

// The formatting locale for dates and numbers follows the interface language,
// not the region choice: English with Region Vietnam stays English while the
// system time zone still follows the region.
function formatLocale(language, dataText) {
  var id = normalizeLocale(language) || BASE
  var data = null
  try { data = JSON.parse(String(dataText || "")) } catch (error) {}
  if (data && typeof data === "object") {
    var found = null
    Object.keys(data).forEach(function(key) {
      if (!found && normalizeLocale(key) === id) found = data[key]
    })
    if (found && (found.formatLocale || found.locale)) return String(found.formatLocale || found.locale).replace(/\.UTF-8$/, "").replace(/_/g, "-")
  }
  var base = id.split("-", 1)[0]
  var usual = { en: "en-US", vi: "vi-VN" }
  if (usual[base]) return usual[base]
  return id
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
    BASE: BASE,
    parse: parse, stringsOf: stringsOf, locales: locales, catalogLocales: catalogLocales,
    normalizeLocale: normalizeLocale, confValue: confValue, localeFrom: localeFrom, formatsFrom: formatsFrom, formatLocale: formatLocale, dateFormat: dateFormat,
    merge: merge, format: format, translate: translate, missingTranslations: missingTranslations, placeholders: placeholders
  }
}
