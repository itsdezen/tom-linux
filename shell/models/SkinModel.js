// The skin the shell draws with: radii, see-through surfaces, motion and
// layout. lib/tom/theme-render.sh resolves the style, the theme and the
// user's choices into skin.json; this fills in what a damaged file lacks, and
// works out the values again when one of them is previewed.

// What each radius the user can set covers, its main role first.
var GROUPS = {
  window: ["window"],
  panel: ["panel", "card", "menu"],
  control: ["control", "field", "item", "badge"],
  dock: ["dock"]
}
// Distances and heights in pixels, the same in every style. Everything between
// two things is one of the first eight; `control` is a button or field, `row`
// a line of a list.
var SPACE = { hair: 2, xs: 4, s: 8, m: 12, l: 16, xl: 24, xxl: 32, huge: 48, control: 32, row: 36 }
var DURATIONS = { fast: 100, normal: 180, slow: 280 }
var MOTION = ["full", "reduced", "none"]
var ROUNDNESS_MAX = 200
var OVERRIDE_MAX = 32

// Tom's fixed default skin as it resolves without a file.
var DEFAULTS = {
  style: "classic",
  source: {
    shape: {
      roundness: 100,
      base: { window: 22, panel: 22, card: 16, menu: 16, control: 10, field: 12, item: 8, badge: 6, dock: 26 },
      overrides: {}
    },
    effects: { transparency: true, blur: true, shadows: true, motion: "full", glass: 50, menu_bar_background: false },
    opacity: { bar: 0.62, panel: 0.80, dock: 0.70 },
    motion: { scale: 1, move: true }
  },
  window: { gaps_in: 6, gaps_out: 12, border: 0, shadow: true, blur: true },
  size: { menu: 264, panel: 380, search: 680, panel_gap: 4 },
  layout: {
    bar: {
      surface: "surface", position: "top", height: 30, floating: false,
      start: ["menu", "app-menu"], center: [],
      end: ["workspaces", "recording", "updates", "microphone", "tray", "keyboard-layout", "battery", "bluetooth", "network", "search", "action-center", "clock"]
    },
    dock: { enabled: true, position: "bottom", autohide: true, icon_size: 52, launcher: "after-first", indicator: "dot", magnification: 100 },
    launcher: "grid",
    switcher: { group: "apps", show: "icons" },
    search: { position: "upper", layout: "spacious" },
    panel: { attach: "item" },
    osd: { layout: "card", position: "top-end" },
    workspaces: { show: 5 },
    lock: { clock: "upper" },
    notifications: { center: "panel", position: "top-end" }
  }
}

function isObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value)
}

function parse(text) {
  try {
    var value = JSON.parse(String(text || ""))
    return isObject(value) ? value : {}
  } catch (error) {
    return {}
  }
}

// `value` where it has the type of `fallback`, in every part of an object.
function fit(value, fallback) {
  if (Array.isArray(fallback)) {
    // A list that went through a QML model is no longer an Array.
    var list = value && typeof value === "object" && typeof value.length === "number" ? Array.prototype.slice.call(value) : null
    return list && list.every(function(item) { return typeof item === "string" }) ? list : fallback
  }
  if (isObject(fallback)) {
    var result = {}
    for (var key in fallback) result[key] = fit(isObject(value) ? value[key] : undefined, fallback[key])
    return result
  }
  if (typeof fallback === "number") return typeof value === "number" && isFinite(value) && value >= 0 ? value : fallback
  return typeof value === typeof fallback ? value : fallback
}

function whole(value, max) {
  return typeof value === "number" && Math.floor(value) === value && value >= 0 && value <= max
}

// Lay previewed settings, a map from setting key to value, over the source.
function withChanges(source, changes) {
  for (var key in changes || {}) {
    var value = changes[key]
    var name = key.replace(/^appearance\./, "").replace(/-/g, "_")
    if (name === "roundness") {
      if (whole(value, ROUNDNESS_MAX)) source.shape.roundness = value
    } else if (name.indexOf("radius.") === 0) {
      name = name.slice(7)
      if (!GROUPS[name]) continue
      if (value === null) delete source.shape.overrides[name]
      else if (whole(value, OVERRIDE_MAX)) source.shape.overrides[name] = value
    } else if (name === "motion") {
      if (MOTION.indexOf(value) >= 0) source.effects.motion = value
    } else if (name === "glass") {
      if (whole(value, 100)) source.effects.glass = value
    } else if (typeof source.effects[name] === "boolean" && typeof value === "boolean") {
      source.effects[name] = value
    }
  }
}

function radii(shape) {
  var result = {}
  for (var group in GROUPS) {
    var own = shape.overrides[group]
    var main = shape.base[group]
    GROUPS[group].forEach(function(role) {
      result[role] = Math.round(own === undefined ? shape.base[role] * shape.roundness / 100
        : main > 0 ? own * shape.base[role] / main : own)
    })
  }
  var dock = shape.overrides.dock
  var share = dock === undefined ? shape.roundness / 100 : shape.base.dock > 0 ? dock / shape.base.dock : 0
  result.icon = Math.min(0.5, 0.225 * share)
  result.pill = shape.roundness > 0
  return result
}

function effective(source) {
  var clear = source.effects.transparency && source.effects.blur
  var glass = 0.72 + (source.effects.glass / 100) * 0.56
  var material = {}
  for (var part in source.opacity) {
    var opacity = clear ? Math.min(0.96, source.opacity[part] * glass) : 1
    material[part] = { opacity: opacity, blur: clear && opacity < 1 }
  }
  if (source.effects.menu_bar_background === false) material.bar = { opacity: 0, blur: false }
  var motion = { move: source.effects.motion === "full" && source.motion.move }
  for (var name in DURATIONS) {
    motion[name] = source.effects.motion === "none" ? 0 : Math.round(DURATIONS[name] * source.motion.scale)
  }
  return { radius: radii(source.shape), glass: source.effects.glass, material: material, motion: motion }
}

// text: skin.json. changes: settings to preview. plain: the CPU draws, so there
// is no blur, shadow or movement, as in config/hypr/rendering.lua.
function resolve(text, changes, plain) {
  var document = parse(text)
  var skin = fit(document, DEFAULTS)
  var overrides = isObject(document.source) && isObject(document.source.shape) ? document.source.shape.overrides : null
  skin.source.shape.overrides = {}
  for (var group in GROUPS) {
    if (isObject(overrides) && whole(overrides[group], OVERRIDE_MAX)) skin.source.shape.overrides[group] = overrides[group]
  }
  withChanges(skin.source, changes)
  if (plain) {
    skin.source.effects.blur = false
    skin.source.effects.shadows = false
    skin.source.effects.motion = "none"
  }
  var values = effective(skin.source)
  for (var key in values) skin[key] = values[key]
  skin.window.shadow = skin.source.effects.shadows
  skin.window.blur = skin.source.effects.blur
  return skin
}

if (typeof module !== "undefined") {
  module.exports = { resolve: resolve, GROUPS: GROUPS, SPACE: SPACE, DEFAULTS: DEFAULTS }
}
