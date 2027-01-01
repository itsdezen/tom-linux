// What `tom display list --json` says about each display, as choices for a list.

var AUTOMATIC = "auto"

function parse(text) {
  try {
    var list = JSON.parse(text)
    return Array.isArray(list) ? list : []
  } catch (problem) { return [] }
}

function size(width, height) { return Math.round(width) + " \u00d7 " + Math.round(height) }
function id(mode, scale) { return mode + " " + scale }
function parts(value) { return { mode: String(value).split(" ")[0], scale: String(value).split(" ")[1] || "1" } }

// The sizes of a display: Automatic, its own resolution with smaller or larger
// things, then the other resolutions.
function sizes(display, t) {
  var automatic = display.sizes.filter(function(item) { return item.automatic })[0]
  var own = t("shell.displays.own", {}, "At full resolution"), other = t("shell.displays.other", {}, "Other resolutions")
  return [{ value: AUTOMATIC, label: t("shell.displays.automatic", {}, "Automatic"), detail: automatic ? size(automatic.width, automatic.height) : "" }]
    .concat(display.sizes.map(function(item) {
      var scale = Number(item.scale)
      var detail = !item.native ? "" : scale === 1 ? t("shell.displays.most_space", {}, "Most space")
        : scale >= 2 && scale % 1 === 0 ? t("shell.displays.sharpest", {}, "Sharpest") : ""
      return { value: id(item.mode, item.scale), label: size(item.width, item.height), detail: detail,
        heading: item.native ? own : other }
    }))
}

function value(display) { return display.chosen ? id(display.mode, display.scale) : AUTOMATIC }

function rate(number) { return String(Math.round(number * 100) / 100) + " Hz" }

function rates(display) {
  return display.rates.map(function(item) { return { value: item.mode, label: rate(item.rate) } })
}

// The rate in use, among those of the resolution.
function currentRate(display) {
  var best = null
  display.rates.forEach(function(item) {
    if (!best || Math.abs(item.rate - display.current.rate) < Math.abs(best.rate - display.current.rate)) best = item
  })
  return best ? best.mode : ""
}

// Whether a change can leave the screen without a picture, so it has to be
// confirmed: another resolution or rate, not another size of things.
function risky(display, mode) {
  var now = display.current
  var want = /^(\d+)x(\d+)@?([\d.]*)/.exec(mode === "preferred" ? display.modes[0] : mode)
  return !!want && (Number(want[1]) !== now.width || Number(want[2]) !== now.height || (want[3] !== "" && Math.abs(Number(want[3]) - now.rate) > 0.5))
}

if (typeof module !== "undefined") module.exports = {
  AUTOMATIC: AUTOMATIC, parse: parse, size: size, parts: parts, sizes: sizes, value: value, rate: rate, rates: rates,
  currentRate: currentRate, risky: risky
}
