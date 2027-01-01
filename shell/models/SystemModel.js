// The Updates and About pages without Quickshell: words for what `tom update
// status --json`, `tom update rollback --json` and `tom system info --json` say.

function msg(t, key, fallback, values) {
  return typeof t === "function" ? t(key, values || {}, fallback) : fallback
}

function parse(text, key) {
  try {
    var value = JSON.parse(String(text || ""))
    return value && typeof value === "object" && value[key] !== undefined ? value : null
  } catch (error) {
    return null
  }
}

function plural(count, one, many) {
  return count + " " + (count === 1 ? one : many)
}

// "5 minutes ago", for a time as ISO 8601; "" for none.
function ago(text, now, t) {
  var then = Date.parse(text || "")
  if (isNaN(then)) return ""
  var minutes = Math.floor((now - then) / 60000)
  // A clock that was set back says nothing about how long it has been.
  if (minutes < 0) return msg(t, "shell.updates.unknown_time", "at an unknown time")
  if (minutes < 1) return msg(t, "shell.updates.just_now", "just now")
  if (minutes < 60) {
    var key = minutes === 1 ? "shell.updates.minute_ago" : "shell.updates.minutes_ago"
    return msg(t, key, plural(minutes, "minute", "minutes") + " ago", { count: minutes })
  }
  if (minutes < 48 * 60) {
    var hours = Math.floor(minutes / 60)
    return msg(t, hours === 1 ? "shell.updates.hour_ago" : "shell.updates.hours_ago",
      plural(hours, "hour", "hours") + " ago", { count: hours })
  }
  var days = Math.floor(minutes / 1440)
  return msg(t, days === 1 ? "shell.updates.day_ago" : "shell.updates.days_ago",
    plural(days, "day", "days") + " ago", { count: days })
}

// --- updates -------------------------------------------------------------------

function headline(data, checking, t) {
  if (checking) return msg(t, "shell.updates.checking", "Checking\u2026")
  if (!data) return msg(t, "shell.updates.reading", "Reading\u2026")
  if (!data.checked_at) return msg(t, "shell.updates.not_checked", "Not checked yet")
  if (data.count === 0) return msg(t, "shell.updates.up_to_date", "Up to date")
  if (data.count === 1) return msg(t, "shell.updates.available_one", "1 update available")
  return msg(t, "shell.updates.available_many", data.count + " updates available", { count: data.count })
}

function checkedText(data, now, t) {
  if (!data || !data.checked_at) return ""
  var when = ago(data.checked_at, now, t)
  return msg(t, "shell.updates.checked", "Checked " + when + ".", { when: when })
}

// Why the last try failed, if it did.
function problemText(data, now, t) {
  if (!data || !data.problem) return ""
  if (!data.checked_at) return data.problem.message
  var when = ago(data.checked_at, now, t)
  return data.problem.message + msg(t, "shell.updates.shown", " Shown is what was found " + when + ".", { when: when })
}

function sourceText(data, t) {
  var source = data.source
  if (source.kind === "package") {
    return msg(t, "shell.updates.source_package", "The package " + source.package + " " + (source.version || ""),
      { package: source.package, version: source.version || "" })
  }
  if (source.kind === "checkout") {
    var branch = source.branch || msg(t, "shell.updates.source_no_branch", "no branch")
    var changed = source.changed ? msg(t, "shell.updates.source_checkout_changed", ", with changes") : ""
    return msg(t, "shell.updates.source_checkout",
      "A git checkout, " + branch + " " + source.commit + changed,
      { branch: branch, commit: source.commit, changed: changed })
  }
  if (source.version) {
    return msg(t, "shell.updates.source_loose_version", "Loose files, " + source.version, { version: source.version })
  }
  return msg(t, "shell.updates.source_loose", "Loose files")
}

function snapshotTitle(snapshot, t) {
  if (snapshot.description) return snapshot.description
  return msg(t, "shell.updates.snapshot", "Snapshot " + snapshot.number, { number: snapshot.number })
}

function rollbackText(preview, t) {
  var files = preview.files
  if (files.added + files.removed + files.changed === 0) return msg(t, "shell.updates.nothing_changed", "Nothing has changed since.")
  return msg(t, "shell.updates.rollback_change",
    "Going back would remove " + plural(files.added, "file", "files") + " made since, bring back " + files.removed
      + " and restore " + files.changed + ".",
    { added: files.added, removed: files.removed, changed: files.changed })
}

function errorText(output, fallback) {
  var lines = String(output || "").split("\n").filter(function(line) { return line.trim() !== "" })
  return lines.length ? lines[0].replace(/^tom: (warning: )?/, "") : fallback
}

// --- about ---------------------------------------------------------------------

function size(bytes) {
  var units = ["bytes", "KiB", "MiB", "GiB", "TiB"], unit = 0
  while (bytes >= 1024 && unit < units.length - 1) { bytes /= 1024; unit++ }
  return (bytes < 10 && unit > 0 ? Math.round(bytes * 10) / 10 : Math.round(bytes)) + " " + units[unit]
}

function unit(t, count, base, one, many) {
  return msg(t, "shell.updates.unit_" + base + (count === 1 ? "_one" : "_many"),
    plural(count, one, many), { count: count })
}

function duration(seconds, t) {
  var minutes = Math.floor(seconds / 60), hours = Math.floor(minutes / 60), days = Math.floor(hours / 24)
  if (days > 0) return unit(t, days, "day", "day", "days") + (hours % 24 ? ", " + unit(t, hours % 24, "hour", "hour", "hours") : "")
  if (hours > 0) return unit(t, hours, "hour", "hour", "hours") + (minutes % 60 ? ", " + unit(t, minutes % 60, "minute", "minute", "minutes") : "")
  return unit(t, minutes, "minute", "minute", "minutes")
}

// The groups of the About page: [{ title, rows: [{ title, detail }] }]. What
// is not known is left out rather than guessed.
function about(info, theme, t) {
  var hardware = info.hardware
  function title(key, fallback) { return msg(t, "shell.about." + key, fallback) }
  function rows(list) {
    return list.filter(function(row) { return row[1] }).map(function(row) { return { title: row[0], detail: String(row[1]) } })
  }
  var disk = hardware.disk
  var machine = (hardware.model || "") + (hardware.virtual_machine
    ? (hardware.model ? ", " : "") + title("virtual_machine", "virtual machine") : "")
  var diskValue = disk ? (disk.free_bytes === null ? ""
    : msg(t, "shell.about.disk_free", size(disk.free_bytes) + " free of " + size(disk.size_bytes),
      { free: size(disk.free_bytes), total: size(disk.size_bytes) })) + (disk.free_bytes === null ? size(disk.size_bytes) : "") : ""
  return [
    { title: title("system", "System"), rows: rows([
      [title("tom", "Tom"), info.tom], [title("based_on", "Based on"), info.base], [title("kernel", "Kernel"), info.kernel],
      [title("architecture", "Architecture"), info.architecture],
      [title("running_for", "Running for"), info.uptime_seconds === null ? "" : duration(info.uptime_seconds, t)]]) },
    { title: title("desktop", "Desktop"), rows: rows([
      [title("hyprland", "Hyprland"), info.desktop.hyprland], [title("quickshell", "Quickshell"), info.desktop.quickshell],
      [title("theme", "Theme"), theme]]) },
    { title: title("hardware", "Hardware"), rows: rows([
      [title("computer", "Computer"), machine],
      [title("processor", "Processor"), hardware.processor],
      [title("threads", "Threads"), hardware.threads],
      [title("memory", "Memory"), hardware.memory_bytes === null ? "" : size(hardware.memory_bytes)]
    ].concat(hardware.graphics.map(function(card) {
      var value = card.driver
        ? msg(t, "shell.about.graphics_driver", card.name + " (" + card.driver + ")", { name: card.name, driver: card.driver })
        : msg(t, "shell.about.graphics_no_driver", card.name + ", without a driver", { name: card.name })
      return [title("graphics", "Graphics"), value]
    })).concat([
      [title("disk", "Disk"), diskValue],
      [title("filesystem", "File system"), disk ? disk.filesystem : ""]])) }
  ].filter(function(group) { return group.rows.length > 0 })
}

if (typeof module !== "undefined") {
  module.exports = {
    parse: parse, ago: ago, headline: headline, checkedText: checkedText, problemText: problemText, sourceText: sourceText,
    snapshotTitle: snapshotTitle, rollbackText: rollbackText, errorText: errorText, size: size, duration: duration, about: about
  }
}
