// The Install Software window without Quickshell: categories, search, and words
// for what `tom catalog` and `tom modules` say. An item is an app, or a module
// as modules() returns it. Every function that returns words takes an optional
// translator `t`; without it the English words below are returned, which the
// model tests use.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

function pluralWord(t, count, oneKey, manyKey, oneFallback, manyFallback, values) {
  var key = count === 1 ? oneKey : manyKey
  var fallback = (count === 1 ? oneFallback : manyFallback).replace("{count}", String(count))
  return msg(t, key, fallback, Object.assign({ count: count }, values || {}))
}

var CATEGORIES = [
  { id: "network", title: "Internet", glyph: "globe", keywords: ["web", "mail", "browser", "chat"] },
  { id: "office", title: "Office", glyph: "document", keywords: ["documents", "productivity", "writing"] },
  { id: "graphics", title: "Graphics", glyph: "palette", keywords: ["drawing", "photo", "picture", "design"] },
  { id: "multimedia", title: "Sound & Video", glyph: "play", keywords: ["music", "film", "movie", "media", "audio"] },
  { id: "gaming", title: "Games", glyph: "gamepad", keywords: ["play"] },
  { id: "development", title: "Development", glyph: "code", keywords: ["programming", "coding"] },
  { id: "utilities", title: "Utilities", glyph: "calculator", keywords: ["tools"] },
  { id: "system", title: "System", glyph: "gauge", keywords: ["administration"] },
  { id: "accessibility", title: "Accessibility", glyph: "user", keywords: ["assistive"] },
  { id: "other", title: "Other", glyph: "grid", keywords: [] }
]

// Modules have categories of their own (modules/schema/module.schema.json).
var MODULE_CATEGORIES = [
  { id: "system", title: "System", glyph: "gauge", keywords: [] },
  { id: "hardware", title: "Hardware", glyph: "display", keywords: ["device", "driver"] },
  { id: "desktop", title: "Desktop", glyph: "layout", keywords: [] },
  { id: "work", title: "Work", glyph: "document", keywords: ["office"] },
  { id: "development", title: "Development", glyph: "code", keywords: ["programming", "coding"] },
  { id: "multimedia", title: "Sound & Video", glyph: "play", keywords: ["music", "film", "media"] },
  { id: "gaming", title: "Games", glyph: "gamepad", keywords: ["play"] },
  { id: "network", title: "Network", glyph: "globe", keywords: ["internet"] },
  { id: "security", title: "Security", glyph: "lock", keywords: ["privacy"] },
  { id: "accessibility", title: "Accessibility", glyph: "user", keywords: ["assistive"] },
  { id: "language", title: "Language", glyph: "keyboard", keywords: ["typing", "input"] },
  { id: "other", title: "Other", glyph: "grid", keywords: [] }
]

function parse(text, key) {
  try {
    var value = JSON.parse(String(text || ""))
    return value && typeof value === "object" && value[key] !== undefined ? value : null
  } catch (error) {
    return null
  }
}

function find(items, id) {
  for (var i = 0; items && i < items.length; i++) if (items[i].id === id) return items[i]
  return null
}

function category(id) { return find(CATEGORIES, id) || find(CATEGORIES, "other") }

function isModule(item) { return !!item && item.kind === "module" }

function about(item) {
  return isModule(item) ? find(MODULE_CATEGORIES, item.category) || find(MODULE_CATEGORIES, "other") : category(item.category)
}

function here(app) { return app.state !== "available" }

// "A", "A and B", "A, B and C"
function join(words, t) {
  return words.length < 2 ? words.join("") : words.slice(0, -1).join(", ") + msg(t, "shell.catalog.join_and", " and ") + words[words.length - 1]
}

function aboutTitle(item, t) {
  var id = item.category
  var kind = isModule(item) ? "category_module" : "category_app"
  return msg(t, "shell.catalog." + kind + "_" + id, about(item).title)
}

// The entry's id among the installed apps.
function entryId(app) { return app.desktop.replace(/\.desktop$/, "") }

// --- what there is -------------------------------------------------------------

// The host platform names Tom knows and the CPU architecture each one uses,
// as in lib/tom/repo_catalog.py and bin/tom-hw-platform.
var PLATFORM_ARCH = {
  "x86": "x86_64",
  "aarch64": "aarch64",
  "aarch64-apple": "aarch64",
  "aarch64-qualcomm": "aarch64",
  "aarch64-n1x": "aarch64",
  "aarch64-gb10": "aarch64"
}

function stringArray(value) {
  if (!Array.isArray(value)) return []
  return value.filter(function(item, index) {
    return typeof item === "string" && item !== "" && value.indexOf(item) === index
  })
}

// The generated catalog/modules.json: { version: 1, modules: [...] }. Returns
// a map by module id, or null when the file is missing or not valid metadata.
function parseMetadata(text) {
  var value = null
  try { value = JSON.parse(String(text || "")) } catch (error) { return null }
  if (!value || typeof value !== "object" || Array.isArray(value) || value.version !== 1 || !Array.isArray(value.modules)) return null
  return metadataMap(value)
}

// Accept a parsed map, a metadata document, an array of entries or the raw
// text. Anything unusable is empty, which keeps every module unrestricted.
function metadataMap(metadata) {
  var result = {}
  var list = null
  if (metadata === null || metadata === undefined) return result
  if (typeof metadata === "string") return parseMetadata(metadata) || {}
  if (Array.isArray(metadata)) list = metadata
  else if (typeof metadata === "object" && Array.isArray(metadata.modules)) list = metadata.modules
  else if (typeof metadata === "object") {
    for (var id in metadata) {
      if (Object.prototype.hasOwnProperty.call(metadata, id) && metadata[id] && typeof metadata[id] === "object") result[id] = metadata[id]
    }
    return result
  }
  if (list) list.forEach(function(entry) {
    if (!entry || typeof entry !== "object" || Array.isArray(entry)) return
    if (typeof entry.id !== "string" || !entry.id) return
    result[entry.id] = entry
  })
  return result
}

// { platform, arch } from a detector platform name, or null when unknown.
function hostFromPlatform(platform) {
  var name = String(platform || "").trim()
  if (!Object.prototype.hasOwnProperty.call(PLATFORM_ARCH, name)) return null
  return { platform: name, arch: PLATFORM_ARCH[name] }
}

// Normalise a fixture or detector host. Unknown or absent fields stay null and
// never make a module incompatible by themselves.
function normalizeHost(host) {
  if (host === null || host === undefined || host === "") return null
  if (typeof host === "string") return hostFromPlatform(host)
  if (typeof host !== "object") return null
  var platform = typeof host.platform === "string" ? host.platform.trim() : ""
  var arch = typeof host.arch === "string" ? host.arch.trim() : ""
  if (arch === "arm64") arch = "aarch64"
  if (arch === "amd64" || arch === "x64") arch = "x86_64"
  if (!platform && arch === "x86_64") platform = "x86"
  if (!arch && platform) {
    var known = hostFromPlatform(platform)
    if (known) arch = known.arch
  }
  if (!platform && !arch) return null
  return { platform: platform || null, arch: arch || null }
}

// { compatible, kind, architectures, platforms, host } for one module item.
// Absent restrictions or an unknown host mean compatible (the neutral default).
function compatibility(module, host) {
  var normalized = normalizeHost(host)
  var architectures = stringArray(module && module.architectures)
  var platforms = stringArray(module && module.platforms)
  var compatible = true, kind = ""
  if (normalized) {
    if (architectures.length && normalized.arch && architectures.indexOf(normalized.arch) < 0) {
      compatible = false
      kind = "architecture"
    } else if (platforms.length && normalized.platform && platforms.indexOf(normalized.platform) < 0) {
      compatible = false
      kind = "platform"
    }
  }
  return { compatible: compatible, kind: kind, architectures: architectures, platforms: platforms, host: normalized }
}

// The localized reason a module cannot be added here, or "".
function incompatibleReason(module, t, host) {
  if (!module) return ""
  var compat = host !== undefined ? compatibility(module, host)
    : (module.compatibility || compatibility(module, null))
  if (compat.compatible || !compat.host) return ""
  if (compat.kind === "architecture") {
    var allowed = join(compat.architectures, t)
    var current = compat.host.arch || ""
    return msg(t, "shell.catalog.incompatible_arch",
      "Needs " + allowed + "; this computer is " + current + ".",
      { architectures: allowed, arch: current })
  }
  if (compat.kind === "platform") {
    var allowedPlatforms = join(compat.platforms, t)
    var platform = compat.host.platform || ""
    return msg(t, "shell.catalog.incompatible_platform",
      "Only for " + allowedPlatforms + "; this computer is " + platform + ".",
      { platforms: allowedPlatforms, platform: platform })
  }
  return ""
}

// `words(key, english)` translates what a manifest says; see I18n.qml.
function moduleText(module, part, words) {
  return words ? words("shell.module." + module.id.replace(/-/g, "_") + "." + part, module[part]) : module[part]
}

// The translated names of modules by their English ones, which `tom` uses.
function moduleNames(listing, t, words) {
  var names = {
    "Your modules": msg(t, "shell.catalog.your_modules", "Your modules"),
    "One of your modules": msg(t, "shell.catalog.one_of_your_modules", "One of your modules")
  }
  if (listing) listing.modules.forEach(function(module) { names[module.name] = moduleText(module, "name", words) })
  return names
}

// A plan or a job of `tom modules` with those names.
function renamed(change, names, words) {
  if (!change || change.kind !== "module") return change
  function name(text) { return Object.prototype.hasOwnProperty.call(names, text) ? names[text] : text }
  var result = Object.assign({}, change, {
    name: change.id ? moduleText(change, "name", words) : name(change.name)
  })
  if (change.scripts) result.scripts = change.scripts.map(name)
  if (change.modules) {
    result.modules = {}
    for (var way in change.modules) result.modules[way] = change.modules[way].map(name)
  }
  return result
}

// The modules of `tom modules list` as items, annotated from the generated
// catalog metadata and the host platform when both are known. Hidden ones
// belong to Tom itself and stay hidden. Metadata only annotates modules that
// have a manifest; a module only in metadata is never invented.
function modules(listing, metadata, host, words) {
  var known = metadataMap(metadata)
  return (listing ? listing.modules : []).map(function(module) {
    var item = { kind: "module" }
    for (var key in module) item[key] = module[key]
    item.english = module.name
    item.name = moduleText(module, "name", words)
    item.description = moduleText(module, "description", words)
    var meta = Object.prototype.hasOwnProperty.call(known, module.id) ? known[module.id] : null
    if (meta) {
      if (Array.isArray(meta.architectures)) item.architectures = stringArray(meta.architectures)
      if (Array.isArray(meta.platforms)) item.platforms = stringArray(meta.platforms)
      if (Array.isArray(meta.apps)) item.apps = stringArray(meta.apps)
    }
    item.compatibility = compatibility(item, host)
    item.compatible = item.compatibility.compatible
    item.incompatibleKind = item.compatibility.kind
    return item
  })
}

function offered(modules) { return modules.filter(function(module) { return !module.hidden }) }

// Rows { id, title, glyph, count }: only categories that have apps, and modules
// if there are any or `place` is about them.
function places(apps, modules, place, t) {
  var rows = [{ id: "all", title: msg(t, "shell.catalog.place_all", "All Apps"), glyph: "store", count: apps.length }]
  var installed = apps.filter(here).length
  if (installed > 0) rows.push({ id: "installed", title: msg(t, "shell.catalog.place_installed", "Installed"), glyph: "check", count: installed })
  CATEGORIES.forEach(function(item) {
    var count = apps.filter(function(app) { return category(app.category) === item }).length
    if (count > 0) rows.push({ id: item.id, title: msg(t, "shell.catalog.category_app_" + item.id, item.title), glyph: item.glyph, count: count })
  })
  var sets = offered(modules || []).length
  if (sets > 0 || place === "modules") rows.push({ id: "modules", title: msg(t, "shell.catalog.place_modules", "Modules"), glyph: "layout", count: sets })
  return rows
}

// The items to show, by name with recommended ones first; modules that are here
// come before the others. A search looks at all apps and modules, best match
// first. `rank` and `fold` are SearchModel.rank and AppModel.fold.
function list(apps, modules, place, query, rank, fold, t) {
  var searching = String(query || "").trim() !== ""
  var sets = place === "modules" && !searching
  var items = searching ? apps.concat(offered(modules)) : sets ? offered(modules) : apps
  var sorted = items.slice().sort(function(a, b) {
    if (sets && here(a) !== here(b)) return here(a) ? -1 : 1
    if (sets && (a.compatible === false) !== (b.compatible === false)) return a.compatible === false ? 1 : -1
    if (a.recommended !== b.recommended) return a.recommended ? -1 : 1
    var left = fold(a.name), right = fold(b.name)
    return left < right ? -1 : left > right ? 1 : 0
  })
  if (searching) {
    return rank(sorted.map(function(item) {
      var kind = about(item)
      return { id: isModule(item) ? item.id : item.package, name: item.name, genericName: item.description, comment: aboutTitle(item, t),
        keywords: kind.keywords.concat(isModule(item) ? ["module", item.english].concat(item.packages, item.provides) : []), item: item }
    }), query, fold).map(function(match) { return match.item })
  }
  if (sets) return sorted
  return sorted.filter(function(app) {
    return place === "all" || (place === "installed" ? here(app) : category(app.category).id === place)
  })
}

function placeTitle(place, t) {
  return place === "all" ? msg(t, "shell.catalog.place_all", "All Apps")
    : place === "installed" ? msg(t, "shell.catalog.place_installed", "Installed")
    : place === "modules" ? msg(t, "shell.catalog.place_modules", "Modules")
    : msg(t, "shell.catalog.category_app_" + category(place).id, category(place).title)
}

function stateText(item, t) {
  if (item.state === "installed") return msg(t, isModule(item) ? "shell.catalog.state_added" : "shell.catalog.state_installed", isModule(item) ? "Added" : "Installed")
  if (item.state === "incomplete") return msg(t, "shell.catalog.state_incomplete", "Needs repair")
  return ""
}

// The word at the end of a row.
function badge(item, searching, t) {
  var state = stateText(item, t)
  if (state) return state
  if (isModule(item) && item.compatible === false) return msg(t, "shell.catalog.state_unavailable", "Unavailable")
  return isModule(item) && searching ? msg(t, "shell.catalog.badge_module", "Module") : item.size || ""
}

// --- modules ---------------------------------------------------------------------

function offers(module, need) { return module.id === need || module.provides.indexOf(need) >= 0 }

// Which modules that are here need this one.
function needing(module, modules) {
  return modules.filter(function(other) {
    return other.id !== module.id && here(other) && other.requires.some(function(need) { return offers(module, need) })
  })
}

// Which others cannot be here together with this one, whoever of them says so.
function excluded(module, modules) {
  function excludes(a, b) { return a.conflicts.some(function(id) { return offers(b, id) }) }
  return modules.filter(function(other) { return other.id !== module.id && (excludes(module, other) || excludes(other, module)) })
}

// What is worth saying about a module before anything else.
function moduleNote(module, modules, t) {
  var unavailable = incompatibleReason(module, t)
  if (unavailable) return unavailable
  if (module.state === "incomplete") return msg(t, "shell.catalog.note_incomplete", "Something of it is missing. Repairing brings it back.")
  var others = needing(module, modules).map(name)
  if (!here(module) || others.length === 0) return ""
  var names = join(others, t)
  if (module.selected) {
    return msg(t, "shell.catalog.note_needed_by", "It is needed by " + names + ", and so it stays for now.", { names: names })
  }
  return msg(t, "shell.catalog.note_came_with", "It came with " + names + ", which needs it, and leaves together with it.", { names: names })
}

function name(item) { return item.name }

// Rows { title, value, detail, link }: `link` is a module to go to.
function moduleFacts(module, modules, plan, size, t) {
  var exact = plan && plan.kind === "module" && plan.id === module.id && !plan.blocked ? plan : null
  var rows = [[msg(t, "shell.catalog.fact_category", "Category"), aboutTitle(module, t)]]
  if (exact && exact.verb === "add" && exact.download_bytes !== null)
    rows.push([msg(t, "shell.catalog.fact_download", "Download"), exact.download_bytes === 0 ? msg(t, "shell.catalog.value_none_here", "None, it is already here") : size(exact.download_bytes)])
  rows.push([msg(t, "shell.catalog.fact_disk", "Space on the disk"), exact && exact.disk_bytes !== null ? size(exact.disk_bytes) : module.size || ""])
  rows.push([msg(t, "shell.catalog.fact_offline", "Without internet"), module.offline && !here(module) ? msg(t, "shell.catalog.value_offline_module", "Can be added from Tom's own media") : ""])
  module.requires.forEach(function(need) {
    var able = modules.filter(function(other) { return offers(other, need) })
    var found = able.filter(here)[0] || (able.length === 1 ? able[0] : null)
    var value = found ? found.name
      : able.length ? msg(t, "shell.catalog.value_one_of", "One of " + join(able.map(name), t), { names: join(able.map(name), t) })
      : need
    value += found && here(found) ? msg(t, "shell.catalog.value_which_here", ", which is here")
      : found ? msg(t, "shell.catalog.value_which_added", ", which is added with it")
      : able.length ? "" : msg(t, "shell.catalog.value_no_module", ", which no module offers yet")
    rows.push([msg(t, "shell.catalog.fact_needs", "Needs"), value, found && !found.hidden ? found.id : ""])
  })
  excluded(module, modules).forEach(function(other) {
    rows.push([msg(t, "shell.catalog.fact_excludes", "Not together with"), other.name + (here(other) ? msg(t, "shell.catalog.value_other_here", ", which is here") : ""), other.hidden ? "" : other.id])
  })
  rows.push([msg(t, "shell.catalog.fact_provides", "Provides"), module.provides.join(", ")])
  rows.push([msg(t, "shell.catalog.fact_programs", "Programs"), module.packages.join(", ")])
  rows.push([msg(t, "shell.catalog.fact_enable", "Turns on"), module.services.enable.join(", ")])
  rows.push([msg(t, "shell.catalog.fact_disable", "Turns off"), module.services.disable.join(", ")])
  rows.push([msg(t, "shell.catalog.fact_files", "Settings files"), module.files.join("\n")])
  rows.push([msg(t, "shell.catalog.fact_scripts", "Scripts"), module.scripts ? msg(t, "shell.catalog.value_scripts_admin", "Runs scripts of its own as administrator") : ""])
  rows.push([msg(t, "shell.catalog.fact_not_yet", "Not possible yet"), module.choices.length ? msg(t, "shell.catalog.value_choosing", "Choosing: " + module.choices.join(", "), { choices: module.choices.join(", ") }) : ""])
  return rows.filter(function(row) { return row[1] }).map(function(row) { return { title: row[0], value: row[1], link: row[2] || "" } })
}

// --- an app or a module --------------------------------------------------------------

// What the button on its page does, or "" if there is nothing to do.
function verb(item) {
  if (!isModule(item)) return here(item) ? "remove" : "install"
  if (!here(item)) return item.compatible === false ? "" : "add"
  return item.selected ? "remove" : ""
}

function verbTitle(verb, t) {
  var fallback = ({ install: "Install", add: "Add", remove: "Remove", apply: "Repair" })[verb] || ""
  return fallback ? msg(t, "shell.catalog.verb_" + verb, fallback) : ""
}

// --- what a change would do ------------------------------------------------------

// "Also installs 2 more packages and updates 1."
function alongside(plan, t) {
  var others = plan.packages.filter(function(item) { return item.name !== plan.package })
  function count(change) { return others.filter(function(item) { return item.change === change }).length }
  if (others.length === 0) return ""
  if (plan.verb === "remove") {
    return pluralWord(t, others.length, "shell.catalog.alongside_remove_one", "shell.catalog.alongside_remove_many",
      "Also removes {count} package that nothing else needs.", "Also removes {count} packages that nothing else needs.")
  }
  var added = count("add"), updated = count("update")
  var parts = []
  if (added) parts.push(pluralWord(t, added, "shell.catalog.alongside_add_one", "shell.catalog.alongside_add_many", "installs {count} more package", "installs {count} more packages"))
  if (updated) parts.push(pluralWord(t, updated, "shell.catalog.alongside_update_one", "shell.catalog.alongside_update_many", "updates {count} package", "updates {count} packages"))
  var joined = parts.join(msg(t, "shell.catalog.alongside_and", " and "))
  return msg(t, "shell.catalog.alongside_also", "Also " + joined + ".", { parts: joined })
}

// Facts about an app: rows { title, value }. `size` is SystemModel.size. The
// catalog's own size is an estimate, for when pacman does not say.
function facts(app, plan, size, t) {
  var exact = plan && plan.id === app.id && !plan.blocked ? plan : null
  var install = exact && exact.verb === "install"
  return [
    [msg(t, "shell.catalog.fact_category", "Category"), msg(t, "shell.catalog.category_app_" + category(app.category).id, category(app.category).title)],
    [msg(t, "shell.catalog.fact_download", "Download"), install && exact.download_bytes !== null ? (exact.download_bytes === 0 ? msg(t, "shell.catalog.value_none_here", "None, it is already here") : size(exact.download_bytes)) : ""],
    [msg(t, "shell.catalog.fact_disk", "Space on the disk"), exact && exact.disk_bytes !== null ? size(exact.disk_bytes) : app.size || ""],
    [msg(t, "shell.catalog.fact_from", "Comes from"), app.source || ""],
    [msg(t, "shell.catalog.fact_offline", "Without internet"), app.offline && !here(app) ? msg(t, "shell.catalog.value_offline_app", "Can be installed from Tom's own media") : ""]
  ].filter(function(row) { return row[1] }).map(function(row) { return { title: row[0], value: row[1], link: "" } })
}

// "+ libcat 2.0-1", for the list of all packages.
function packageLine(item, t) {
  var prefix = ({ add: "Install ", update: "Update ", remove: "Remove " })[item.change]
  var shown = item.change === "add" ? msg(t, "shell.catalog.package_add", prefix)
    : item.change === "update" ? msg(t, "shell.catalog.package_update", prefix)
    : item.change === "remove" ? msg(t, "shell.catalog.package_remove", prefix) : prefix
  return shown + item.name + (item.version ? " " + item.version : "")
}

// The question before a change: { title, points, packages, accept, danger }.
// Said before anything is built: nobody has checked what that runs.
function builtPoint(plan, t) {
  var names = plan.built || []
  return names.length ? msg(t, "shell.catalog.question_built", "Builds " + join(names, t) + " on this computer from the AUR, whose packages anyone can offer and Arch does not check. This can take long.", { names: join(names, t) }) : ""
}

function question(plan, size, t) {
  if (plan.kind === "module") return moduleQuestion(plan, size, t)
  var remove = plan.verb === "remove"
  var points = [
    remove ? msg(t, "shell.catalog.question_remove_point", plan.name + " leaves this computer, with its settings for all users.", { name: plan.name })
      : msg(t, "shell.catalog.question_install_point", plan.name + " is installed for everyone on this computer.", { name: plan.name }),
    alongside(plan, t), builtPoint(plan, t)]
  if (!remove && plan.download_bytes) points.push(msg(t, "shell.catalog.question_downloads", "Downloads " + size(plan.download_bytes) + ".", { size: size(plan.download_bytes) }))
  if (plan.disk_bytes) {
    var disk = size(plan.disk_bytes)
    points.push(remove ? msg(t, "shell.catalog.question_frees_disk", "Frees " + disk + " on the disk.", { size: disk })
      : msg(t, "shell.catalog.question_needs_disk", "Needs " + disk + " on the disk.", { size: disk }))
  }
  if (remove) points.push(msg(t, "shell.catalog.question_docs_stay", "Your documents stay."))
  return { title: remove ? msg(t, "shell.catalog.question_remove_title", "Remove " + plan.name + "?", { name: plan.name })
      : msg(t, "shell.catalog.question_install_title", "Install " + plan.name + "?", { name: plan.name }),
    accept: remove ? msg(t, "shell.catalog.verb_remove", "Remove") : msg(t, "shell.catalog.verb_install", "Install"), danger: remove,
    points: points.filter(function(point) { return point }), packages: plan.packages.map(function(item) { return packageLine(item, t) }) }
}

// Lists everything in `packages`, since a module is more than its packages.
function moduleQuestion(plan, size, t) {
  var remove = plan.verb === "remove"
  function count(change) { return plan.packages.filter(function(item) { return item.change === change }).length }
  function packages(wordKey, change) {
    var n = count(change)
    if (!n) return ""
    var word = ({ add: "Installs", update: "Updates", remove: "Removes" })[change] || wordKey
    return pluralWord(t, n, wordKey + "_one", wordKey + "_many",
      word + " {count} package", word + " {count} packages") + "."
  }
  function named(key, fallback, names) {
    if (!names.length) return ""
    return msg(t, key, fallback + " " + join(names, t) + ".", { names: join(names, t) })
  }
  function lines(key, fallback, names) {
    return names.map(function(name) { return msg(t, key, fallback + " " + name, { name: name }) })
  }
  var points = [
    remove ? msg(t, "shell.catalog.module_question_remove", plan.name + " leaves this computer, for everyone who uses it.", { name: plan.name })
      : plan.verb === "apply" ? msg(t, "shell.catalog.module_question_apply", "Brings back what is missing.")
      : msg(t, "shell.catalog.module_question_add", plan.name + " is added for everyone who uses this computer.", { name: plan.name }),
    plan.modules.add.length ? msg(t, "shell.catalog.module_question_adds", "Also adds " + join(plan.modules.add, t) + ", which it needs.", { names: join(plan.modules.add, t) }) : "",
    plan.modules.remove.length ? msg(t, "shell.catalog.module_question_removes", "Also removes " + join(plan.modules.remove, t) + ", which nothing else needs.", { names: join(plan.modules.remove, t) }) : "",
    packages("shell.catalog.module_packages_install", "add"),
    packages("shell.catalog.module_packages_update", "update"),
    packages("shell.catalog.module_packages_remove", "remove"),
    builtPoint(plan, t),
    (plan.kept || []).map(function(item) {
      return msg(t, "shell.catalog.module_package_stays", item.name + " stays: it is needed by " + join(item.needed_by, t) + ".", { name: item.name, needed_by: join(item.needed_by, t) })
    }).join(" "),
    plan.download_bytes ? msg(t, "shell.catalog.question_downloads", "Downloads " + size(plan.download_bytes) + ".", { size: size(plan.download_bytes) }) : "",
    plan.disk_bytes ? (remove ? msg(t, "shell.catalog.question_frees_disk", "Frees " + size(plan.disk_bytes) + " on the disk.", { size: size(plan.disk_bytes) })
      : msg(t, "shell.catalog.question_needs_disk", "Needs " + size(plan.disk_bytes) + " on the disk.", { size: size(plan.disk_bytes) })) : "",
    // They are only enabled: nothing starts or stops them now.
    named("shell.catalog.module_enable_next", "From the next start of the computer, turns on", plan.services.enable),
    named("shell.catalog.module_disable_next", "From the next start of the computer, turns off", plan.services.disable),
    plan.scripts.length ? msg(t, "shell.catalog.module_scripts", "Runs scripts of " + join(plan.scripts, t) + " as administrator.", { names: join(plan.scripts, t) }) : "",
    remove ? msg(t, "shell.catalog.question_docs_stay", "Your documents stay.") : ""
  ]
  var title
  if (remove) title = msg(t, "shell.catalog.module_question_remove_title", "Remove " + plan.name + "?", { name: plan.name })
  else if (plan.verb === "add") title = msg(t, "shell.catalog.module_question_add_title", "Add " + plan.name + "?", { name: plan.name })
  else if (plan.verb === "apply") title = msg(t, "shell.catalog.module_question_repair", "Repair your modules?")
  else title = msg(t, "shell.catalog.module_question_apply_title", "Repair " + plan.name + "?", { name: plan.name })
  return { title: title, accept: verbTitle(plan.verb, t), danger: remove, points: points.filter(function(point) { return point }),
    packages: plan.packages.map(function(item) { return packageLine(item, t) })
      .concat(lines("shell.catalog.module_file_add", "Add file", plan.files.add), lines("shell.catalog.module_file_remove", "Remove file", plan.files.remove)) }
}

// --- the change that goes on -------------------------------------------------------

function job(text) {
  var value = parse(text, "phase")
  return value && value.key && value.name ? value : null
}

function running(job) { return !!job && !job.ended_at }

function jobTitle(job, t) {
  var words = ({ install: ["Installing ", "installed"], add: ["Adding ", "added"], apply: ["Repairing ", "repaired"] })[job.verb] || ["Removing ", "removed"]
  if (running(job)) {
    if (job.verb === "apply") return msg(t, "shell.catalog.job_installing_modules", words[0] + "your modules")
    var runningKey = ({ install: "shell.catalog.job_installing", add: "shell.catalog.job_adding", remove: "shell.catalog.job_removing" })[job.verb] || "shell.catalog.job_removing"
    return msg(t, runningKey, words[0] + job.name, { name: job.name })
  }
  if (job.phase === "done") {
    if (job.verb === "apply") return msg(t, "shell.catalog.job_done_repaired_modules", job.name + " are " + words[1], { name: job.name })
    return msg(t, "shell.catalog.job_done_" + (job.verb === "install" || job.verb === "add" || job.verb === "apply" ? job.verb + "ed" : "removed"),
      job.name + " is " + words[1], { name: job.name })
  }
  if (job.phase === "cancelled") return msg(t, "shell.catalog.job_cancelled", "Nothing was changed")
  var failedKey = ({ install: "shell.catalog.job_failed_install", add: "shell.catalog.job_failed_add", apply: "shell.catalog.job_failed_apply" })[job.verb] || "shell.catalog.job_failed_remove"
  return msg(t, failedKey, job.name + " could not be " + words[1], { name: job.name })
}

function jobDetail(job, t) {
  if (job.phase === "failed") return job.problem ? job.problem.message : ""
  if (!running(job)) return ""
  var of = job.step > 0 && job.steps >= job.step ? " " + job.step + " of " + job.steps : ""
  if (job.phase === "waiting") return msg(t, "shell.catalog.job_waiting", "Waiting for permission")
  if (job.phase === "preparing") return msg(t, "shell.catalog.job_preparing", "Getting ready")
  if (job.phase === "downloading") {
    return of ? msg(t, "shell.catalog.job_downloading_file", "Downloading file" + of, { current: job.step, total: job.steps })
      : msg(t, "shell.catalog.job_downloading", "Downloading")
  }
  if (job.phase === "building") {
    return of ? msg(t, "shell.catalog.job_building_pkg_of", "Building package" + of, { current: job.step, total: job.steps })
      : msg(t, "shell.catalog.job_building_pkg", "Building")
  }
  if (job.phase === "checking") return msg(t, "shell.catalog.job_checking", "Checking the files")
  if (job.phase === "installing") {
    return of ? msg(t, "shell.catalog.job_installing_pkg_of", "Installing package" + of, { current: job.step, total: job.steps })
      : msg(t, "shell.catalog.job_installing_pkg", "Installing")
  }
  if (job.phase === "removing") {
    return of ? msg(t, "shell.catalog.job_removing_pkg_of", "Removing package" + of, { current: job.step, total: job.steps })
      : msg(t, "shell.catalog.job_removing_pkg", "Removing")
  }
  if (job.phase === "finishing") return msg(t, "shell.catalog.job_finishing", "Finishing")
  return msg(t, "shell.catalog.job_working", "Working")
}

// 0 to 1, or -1 while nobody can tell. A file counts once the next one starts,
// because pacman does not say how far it is within one.
function fraction(job) {
  var part = job.steps > 0 ? Math.min(job.step, job.steps) / job.steps : 0
  var before = job.steps > 0 ? Math.max(Math.min(job.step, job.steps) - 1, 0) / job.steps : 0
  if (job.phase === "downloading") return before * 0.6
  if (job.phase === "checking") return 0.6
  if (job.phase === "installing") return 0.6 + part * 0.35
  if (job.phase === "removing") return part * 0.95
  if (job.phase === "finishing") return 0.97
  return -1
}

if (typeof module !== "undefined") {
  module.exports = {
    CATEGORIES: CATEGORIES, MODULE_CATEGORIES: MODULE_CATEGORIES, PLATFORM_ARCH: PLATFORM_ARCH,
    parse: parse, parseMetadata: parseMetadata, metadataMap: metadataMap, find: find, category: category, about: about, aboutTitle: aboutTitle, here: here,
    hostFromPlatform: hostFromPlatform, normalizeHost: normalizeHost, compatibility: compatibility, incompatibleReason: incompatibleReason,
    isModule: isModule, modules: modules, moduleNames: moduleNames, renamed: renamed, offered: offered, badge: badge, needing: needing, excluded: excluded, moduleNote: moduleNote,
    moduleFacts: moduleFacts, verb: verb, verbTitle: verbTitle, entryId: entryId, places: places, list: list,
    placeTitle: placeTitle, stateText: stateText, alongside: alongside, facts: facts, packageLine: packageLine, question: question,
    job: job, running: running, jobTitle: jobTitle, jobDetail: jobDetail, fraction: fraction
  }
}
