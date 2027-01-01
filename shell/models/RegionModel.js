// The language and region of the system, the time zones, and what xkeyboard-config
// calls the variants of a keyboard layout.

var ZONES = [
  "UTC", "Asia/Ho_Chi_Minh", "Asia/Bangkok", "Asia/Singapore", "Asia/Tokyo", "Asia/Seoul",
  "Asia/Shanghai", "Asia/Kolkata", "Asia/Dubai", "Europe/London", "Europe/Paris", "Europe/Berlin",
  "Europe/Madrid", "Europe/Rome", "Europe/Moscow", "Africa/Cairo", "Africa/Johannesburg",
  "America/New_York", "America/Chicago", "America/Denver", "America/Los_Angeles",
  "America/Sao_Paulo", "Australia/Sydney", "Pacific/Auckland"
]

// evdev.lst: "! variant", then lines such as "  dvorak   us: English (Dvorak)".
// Returns { us: [{ value, label }] }.
function variants(text) {
  var result = {}, inside = false
  String(text || "").split("\n").forEach(function(line) {
    if (line.charAt(0) === "!") { inside = /^!\s*variant\b/.test(line); return }
    var found = inside && /^\s*(\S+)\s+([^\s:]+):\s*(.+?)\s*$/.exec(line)
    if (!found) return
    if (!result[found[2]]) result[found[2]] = []
    result[found[2]].push({ value: found[1], label: found[3] })
  })
  return result
}

// The variables of /etc/locale.conf that say which language and formats.
function system(text) {
  var values = {}
  String(text || "").split("\n").forEach(function(line) {
    var found = /^\s*(LANG|LC_TIME)=["']?([^"'\s]*)/.exec(line)
    if (found) values[found[1]] = found[2]
  })
  return { language: values.LANG || "", region: values.LC_TIME || values.LANG || "" }
}

// What the two settings ask of the system, as bin/tom-region-locale reads them,
// or null while both have their defaults.
function wanted(settings) {
  var by = function(key) { return (settings || []).filter(function(item) { return item.key === key })[0] || null }
  var pick = function(setting) { return setting && (setting.choices || []).filter(function(item) { return item.value === setting.value })[0] || null }
  var one = by("language.locale"), two = by("language.format")
  var language = pick(one), region = pick(two)
  if (!language || !language.locale || !region) return null
  if (one.source !== "config" && two.source !== "config") return null
  var formats = two.source === "config" ? region.value : language.locale
  return { language: region.group === language.value ? formats : language.locale, region: formats }
}

if (typeof module !== "undefined") module.exports = { ZONES: ZONES, variants: variants, system: system, wanted: wanted }
