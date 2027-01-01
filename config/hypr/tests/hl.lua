-- A strict stand-in for Hyprland's Lua API, to run the configuration without
-- Hyprland: it knows only the functions, options and events the configuration
-- uses, as named in the source of Hyprland 0.57.2, and fails on others. It
-- proves that the files load and what they ask for, not what Hyprland does.
--
-- Usage: hl.lua <configuration> <script>. The script runs after the
-- configuration, with `record` holding what was called.

record = { config = {}, env = {}, binds = {}, order = {}, rules = {}, layers = {}, monitors = {}, events = {}, handlers = {}, commands = {},
  dispatched = {}, notices = {}, timers = {}, devices = {} }

local unpack = table.unpack or unpack

local function set(names)
  local found = {}
  for name in names:gmatch("%S+") do found[name] = true end
  return found
end

local OPTIONS = set([[
  general.layout general.resize_on_border general.gaps_in general.gaps_out general.border_size
  general.col.active_border general.col.inactive_border
  group.col.border_active group.col.border_inactive
  group.groupbar.font_size group.groupbar.height group.groupbar.gradients group.groupbar.indicator_height
  group.groupbar.gradient_rounding group.groupbar.text_color group.groupbar.text_color_inactive
  group.groupbar.col.active group.groupbar.col.inactive
  decoration.rounding decoration.shadow.enabled decoration.shadow.color decoration.shadow.range decoration.shadow.offset
  decoration.blur.enabled decoration.blur.size decoration.blur.passes
  animations.enabled dwindle.preserve_split dwindle.force_split
  misc.disable_hyprland_logo misc.disable_watchdog_warning misc.disable_splash_rendering misc.background_color misc.focus_on_activate misc.allow_session_lock_restore
  misc.key_press_enables_dpms misc.mouse_move_enables_dpms misc.mouse_move_focuses_monitor
  cursor.hide_on_key_press cursor.no_warps binds.hide_special_on_workspace_change
  xwayland.force_zero_scaling ecosystem.no_update_news ecosystem.no_donation_nag
  input.kb_layout input.kb_variant input.kb_options input.repeat_rate input.repeat_delay input.follow_mouse
  input.float_switch_override_focus
  input.sensitivity input.left_handed input.natural_scroll
  input.touchpad.natural_scroll input.touchpad.tap_to_click input.touchpad.tap_and_drag
  input.touchpad.drag_lock input.touchpad.disable_while_typing
  input.touchpad.clickfinger_behavior
]])
local EVENTS = set("hyprland.start config.reloaded window.active workspace.active window.minimize monitor.added monitor.removed input.keyboard.key")
local BIND_OPTIONS = set("description repeating locked mouse")
local DISPATCHERS = set([[
  global send_key_state focus layout exec_cmd window.close window.fullscreen window.float window.drag window.resize
  window.cycle_next window.bring_to_top window.move
  group.toggle group.next group.prev workspace.toggle_special
]])

local function flatten(value, prefix)
  -- Lists, such as a shadow offset, are values.
  if type(value) ~= "table" or value[1] ~= nil then
    assert(OPTIONS[prefix], "unknown option: " .. prefix)
    record.config[prefix] = value
    return
  end
  for key, inner in pairs(value) do flatten(inner, prefix == "" and key or prefix .. "." .. key) end
end

-- hl.dsp.window.move({...}) returns { name = "window.move", args = {...} }.
local function dispatchers(prefix)
  return setmetatable({}, {
    __index = function(_, key)
      local name = prefix .. key
      if prefix == "" and (key == "window" or key == "group" or key == "workspace") then return dispatchers(key .. ".") end
      assert(DISPATCHERS[name], "unknown dispatcher: hl.dsp." .. name)
      return function(args) return { name = name, args = args } end
    end,
  })
end

world = { windows = {}, monitors = WORLD_MONITORS or {}, active = nil, workspace = { id = 1, name = "1", windows = 0 }, monitor = { name = "DP-1" } }

hl = {
  dsp = dispatchers(""),
  notification = { create = function(spec) assert(spec.text and spec.duration); table.insert(record.notices, spec.text) end },
  config = function(value) flatten(value, "") end,
  get_config = function(key) return record.config[key] end,
  env = function(name, value) assert(type(value) == "string"); record.env[name] = value end,
  device = function(spec)
    assert(type(spec.name) == "string" and not spec.name:find("[%u ,]"), "not a device name")
    record.devices[spec.name] = spec
  end,
  -- Hyprland refuses a scale that leaves parts of pixels, with a message on the screen.
  monitor = function(spec)
    assert(type(spec.output) == "string" and spec.mode and spec.position and spec.scale, "an incomplete rule for a display")
    table.insert(record.monitors, spec)
  end,
  gesture = function(spec) assert(spec.fingers and spec.direction and spec.action) end,
  curve = function(name, spec) assert(type(name) == "string" and spec.type and spec.points) end,
  animation = function(spec) assert(spec.leaf and spec.enabled ~= nil) end,
  layer_rule = function(spec) assert(spec.match.namespace); table.insert(record.layers, spec) end,
  window_rule = function(spec) assert(spec.match); table.insert(record.rules, spec) end,
  -- Every handler of an event runs, in order; a removed one does not.
  on = function(event, handler)
    assert(EVENTS[event], "unknown event: " .. event)
    local handlers = record.handlers[event] or {}
    record.handlers[event] = handlers
    handlers[#handlers + 1] = handler
    record.events[event] = function(...)
      for _, each in ipairs({ unpack(handlers) }) do each(...) end
    end
    return { remove = function()
      for at, each in ipairs(handlers) do
        if each == handler then table.remove(handlers, at) break end
      end
      if #handlers == 0 then record.events[event] = nil end
    end }
  end,
  exec_cmd = function(command) table.insert(record.commands, command) end,
  timer = function(handler, options)
    assert(options.timeout > 0 and options.type == "oneshot")
    table.insert(record.timers, handler)
  end,
  dispatch = function(dispatcher) assert(dispatcher.name); table.insert(record.dispatched, dispatcher) end,
  bind = function(keys, handler, options)
    assert(type(handler) == "function" or handler.name, "no handler for " .. keys)
    for name in pairs(options or {}) do assert(BIND_OPTIONS[name], "unknown bind option: " .. name) end
    assert(not record.binds[keys], "bound twice: " .. keys)
    record.binds[keys] = { handler = handler, options = options or {} }
    table.insert(record.order, keys)
  end,
  unbind = function(keys) record.binds[keys] = nil end,
  get_layers = function(filter) return filter.namespace == "tom-bar" and world.shell and { {} } or {} end,
  get_active_window = function() return world.active end,
  get_active_workspace = function() return world.workspace end,
  get_monitors = function() return world.monitors end,
  get_active_monitor = function() return world.monitor end,
  get_windows = function(filter)
    local found = {}
    for _, window in ipairs(world.windows) do
      if not filter or window.class == filter.class then found[#found + 1] = window end
    end
    return found
  end,
}

-- Press a bound shortcut and return what was dispatched, one line each.
function press(keys)
  record.dispatched, record.commands, record.notices, record.timers = {}, {}, {}, {}
  local handler = assert(record.binds[keys], "not bound: " .. keys).handler
  if type(handler) == "function" then handler() else hl.dispatch(handler) end
  for _, timer in ipairs(record.timers) do timer() end
  local lines = {}
  for _, dispatcher in ipairs(record.dispatched) do
    local parts = {}
    for key, value in pairs(type(dispatcher.args) == "string" and { dispatcher.args } or dispatcher.args or {}) do
      parts[#parts + 1] = key .. "=" .. tostring(type(value) == "table" and (value.address or value.id) or value)
    end
    table.sort(parts)
    lines[#lines + 1] = dispatcher.name .. "(" .. table.concat(parts, " ") .. ")"
  end
  for _, command in ipairs(record.commands) do lines[#lines + 1] = "exec " .. command end
  for _, text in ipairs(record.notices) do lines[#lines + 1] = "notice " .. text end
  return table.concat(lines, "\n")
end

local configuration, script = arg[1], arg[2]
dofile(configuration)
dofile(script)
