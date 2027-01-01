// The main keyboard from `hyprctl devices -j`: { codes, index, name }.
function keyboard(text) {
  var data
  try { data = JSON.parse(text) } catch (error) { data = null }
  var all = data && Array.isArray(data.keyboards) ? data.keyboards : []
  var main = all.filter(function(item) { return item.main })[0] || all[0]
  if (!main) return { codes: [], index: 0, name: "" }
  return {
    codes: String(main.layout || "").split(",").map(function(code) { return code.trim() }).filter(function(code) { return code !== "" }),
    index: Number(main.active_layout_index) || 0,
    name: String(main.active_keymap || "")
  }
}

if (typeof module !== "undefined") {
  module.exports = { keyboard: keyboard }
}
