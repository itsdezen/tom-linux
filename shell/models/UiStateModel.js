// One shape for the loading, empty, unavailable and error states of read-only
// shell views. The QML component StateNotice draws it with theme colors; the
// functions here only choose the kind and words, so Node tests cover them.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

var ICONS = { loading: "reset", empty: "info", unavailable: "info", error: "info" }

// { kind, tone, text, icon, alert, show }: ready has no text.
function state(kind, text) {
  var shown = kind !== "ready" && !!text
  return {
    kind: kind,
    tone: kind === "ready" ? "" : kind,
    text: text || "",
    icon: shown ? (ICONS[kind] || "") : "",
    alert: kind === "error",
    show: shown
  }
}

function ready() { return state("ready", "") }

function describe(kind, t, key, fallback, values) {
  return state(kind, msg(t, key, fallback, values))
}

function error(text) { return text ? state("error", String(text)) : ready() }

// --- pickers and devices -------------------------------------------------------

function wifi(network, count, t) {
  if (!network || !network.available) {
    return describe("unavailable", t, "shell.state.networking_off",
      "Networking is not running, so Tom cannot show or join networks.")
  }
  if (!network.wifi) {
    return describe("unavailable", t, "shell.state.no_wifi_adapter", "No Wi-Fi adapter was found.")
  }
  if (!network.wifiEnabled) {
    return describe("unavailable", t, "shell.state.wifi_off", "Wi-Fi is off. Turn it on to see networks nearby.")
  }
  if (count > 0) return ready()
  if (network.scanning) {
    return describe("loading", t, "shell.state.wifi_scanning", "Looking for networks\u2026")
  }
  return describe("empty", t, "shell.state.wifi_empty", "No Wi-Fi networks found.")
}

function bluetooth(adapter, counts, t) {
  if (!adapter || !adapter.available) {
    return describe("unavailable", t, "shell.state.no_bluetooth_adapter", "No Bluetooth adapter was found.")
  }
  if (!adapter.enabled) {
    return describe("unavailable", t, "shell.state.bluetooth_off", "Bluetooth is off. Turn it on to use wireless devices.")
  }
  var mine = counts && Number(counts.mine) || 0
  var nearby = counts && Number(counts.nearby) || 0
  if (mine + nearby > 0) return ready()
  if (adapter.scanning) {
    return describe("loading", t, "shell.state.bluetooth_scanning", "Looking for new devices\u2026")
  }
  return describe("empty", t, "shell.state.bluetooth_empty", "No Bluetooth devices found.")
}

function sound(audio, t) {
  var outputs = audio && Array.isArray(audio.outputs) ? audio.outputs : []
  if (!audio || (!audio.available && outputs.length === 0)) {
    return describe("unavailable", t, "shell.state.no_sound_output", "No sound output was found.")
  }
  if (outputs.length === 0) {
    return describe("empty", t, "shell.state.sound_no_outputs", "No sound outputs are available.")
  }
  return ready()
}

function microphone(audio, t) {
  if (!audio || !audio.available || audio.inputAvailable) return ready()
  return describe("unavailable", t, "shell.state.no_microphone", "No microphone was found.")
}

// Words of the battery row; the percentage line comes from StatusModel.
function power(battery, t) {
  var present = !!battery && !!battery.present
  return {
    title: present ? msg(t, "shell.state.battery", "Battery") : msg(t, "shell.state.no_battery", "No battery"),
    detail: present ? "" : msg(t, "shell.state.mains_power", "Running on mains power")
  }
}

function powerModes(controls, t) {
  var count = controls && Array.isArray(controls.powerModes) ? controls.powerModes.length : 0
  if (!controls || !controls.hasPowerMode || count > 0) return ready()
  return describe("empty", t, "shell.state.no_power_modes", "No power modes are available.")
}

// --- catalog and modules -------------------------------------------------------

function catalog(spec, t) {
  spec = spec || {}
  if (spec.error) return state("error", String(spec.error))
  if (spec.rows > 0) return ready()
  var query = String(spec.query || "").trim()
  if (!spec.listing) {
    return spec.sets
      ? describe("loading", t, "shell.catalog.reading_modules", "Reading the modules\u2026")
      : describe("loading", t, "shell.catalog.reading_catalog", "Reading the catalog\u2026")
  }
  if (spec.empty && spec.sets) {
    return describe("empty", t, "shell.catalog.empty_modules",
      "Tom has no modules yet. They will come with updates of Tom, and add everything for one purpose at once, such as programming or games.")
  }
  if (spec.empty) {
    return describe("empty", t, "shell.catalog.empty_catalog",
      "The catalog is still empty: no apps or modules are listed yet. Until then, Help shows how to install apps in a terminal.")
  }
  if (query) {
    return describe("empty", t, "shell.catalog.no_match",
      "No app or module matches \u201c" + query + "\u201d. Try fewer or other words. Help shows how to find more in a terminal.",
      { query: query })
  }
  return describe("empty", t, "shell.catalog.nothing_here", "There is nothing here any more.")
}

// --- Help ----------------------------------------------------------------------

function helpSidebar(spec, t) {
  spec = spec || {}
  if (spec.rows > 0) return ready()
  if (spec.searching) {
    return describe("empty", t, "shell.help.nothing_found", "Nothing found. Try fewer or other words.")
  }
  if (!spec.topics) {
    return describe("error", t, "shell.help.topics_missing",
      "The help topics could not be read. Reinstalling Tom brings them back.")
  }
  return ready()
}

function helpTopic(topic, t) {
  if (topic) return ready()
  return describe("unavailable", t, "shell.help.topics_missing",
    "The help topics could not be read. Reinstalling Tom brings them back.")
}

function helpManual(manual, path, t) {
  if (manual) return ready()
  return describe("error", t, "shell.help.manual_missing",
    "The manual could not be read from " + path + ". Reinstalling Tom brings it back. The help topics still work.",
    { path: path })
}

function diagnostics(spec, t) {
  spec = spec || {}
  if (spec.error) return state("error", String(spec.error))
  if (spec.report) return ready()
  if (spec.gathering) return describe("loading", t, "shell.common.reading", "Reading\u2026")
  return describe("empty", t, "shell.help.no_report", "No report has been read yet.")
}

// --- Settings -------------------------------------------------------------------

function updates(service, t) {
  if (!service) return describe("loading", t, "shell.common.reading", "Reading\u2026")
  if (service.error && !service.data) return state("error", String(service.error))
  if (!service.data) {
    return service.checking
      ? describe("loading", t, "shell.updates.checking", "Checking\u2026")
      : describe("loading", t, "shell.common.reading", "Reading\u2026")
  }
  return ready()
}

function about(service, t) {
  if (!service) return describe("loading", t, "shell.common.reading", "Reading\u2026")
  if (service.error) return state("error", String(service.error))
  if (!service.data) return describe("loading", t, "shell.common.reading", "Reading\u2026")
  return ready()
}

function shortcutEditor(spec, t) {
  spec = spec || {}
  if (!spec.loaded) return describe("loading", t, "shell.common.reading", "Reading\u2026")
  if (spec.errors && spec.errors.length > 0) {
    var message = msg(t, "shell.settings.shortcuts_errors",
      "Nothing can be applied until this is corrected in the file:")
    return state("error", message + "\n" + spec.errors.join("\n"))
  }
  if (spec.count === 0) {
    return describe("empty", t, "shell.settings.no_action_matches", "No action matches.")
  }
  return ready()
}

// --- Action Center and menu ----------------------------------------------------

function notifications(count, t) {
  if (count > 0) return ready()
  return describe("empty", t, "shell.ui.no_notifications", "No notifications")
}

function menu(count, t) {
  if (count > 0) return ready()
  return describe("empty", t, "shell.state.menu_empty", "No menu actions are available.")
}

if (typeof module !== "undefined") {
  module.exports = {
    ready: ready, state: state, error: error,
    wifi: wifi, bluetooth: bluetooth, sound: sound, microphone: microphone, power: power, powerModes: powerModes,
    catalog: catalog, helpSidebar: helpSidebar, helpTopic: helpTopic, helpManual: helpManual, diagnostics: diagnostics,
    updates: updates, about: about, shortcutEditor: shortcutEditor,
    notifications: notifications, menu: menu
  }
}
