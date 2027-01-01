-- What each action in keybindings.json does. Bindings name an action, never a
-- command, so a preset or a user file only decides about keys.
--
--   tom.bind("SUPER + C", "app.copy", "Copy")   bind an action
--   tom.actions["app.copy"]                     the function itself
--

local actions = {}
tom.actions = actions

-- --- helpers ----------------------------------------------------------------

function tom.quote(text)
  return "'" .. tostring(text):gsub("'", "'\\''") .. "'"
end

local function installed(program)
  for directory in (os.getenv("PATH") or "/usr/local/bin:/usr/bin"):gmatch("[^:]+") do
    if tom.exists(directory .. "/" .. program) then return true end
  end
  return false
end

-- Drawn by Hyprland itself, so it also works when the shell does not.
function tom.notice(text)
  hl.notification.create({ text = text, duration = 5000, icon = "info" })
end

-- An action that runs a program, or says that the program is missing.
local function run(program, arguments)
  return function()
    if installed(program) then
      hl.exec_cmd(program .. " " .. arguments)
    else
      tom.notice("This needs " .. program .. ", which is not installed.")
    end
  end
end

local function shell(call)
  return run("quickshell", "ipc -p " .. tom.quote(tom.path .. "/shell") .. " call shell " .. call)
end

local function dispatch(dispatcher)
  return function() hl.dispatch(dispatcher) end
end

local function tagged(window, name)
  for _, tag in ipairs(window and window.tags or {}) do
    -- Tags set by a rule end in "*".
    if tag:gsub("%*$", "") == name then return true end
  end
  return false
end

-- Press and release a shortcut in whatever has the focus, which can also be a
-- panel of the shell. One call for both sometimes leaves the key stuck.
-- https://github.com/hyprwm/Hyprland/discussions/14099
local down = {}
local function release(name)
  local pressed = down[name]
  if not pressed then return end
  down[name] = nil
  hl.dispatch(hl.dsp.send_key_state({ mods = pressed.mods, key = pressed.key, state = "up" }))
  if pressed.after then pressed.after() end
end

local function send(mods, key, after)
  -- A held shortcut repeats faster than its key is let go again.
  local name = mods .. " " .. key
  release(name)
  local pressed = { mods = mods, key = key, after = after }
  down[name] = pressed
  hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "down" }))
  hl.timer(function()
    if down[name] == pressed then release(name) end
  end, { timeout = 50, type = "oneshot" })
end

-- --- in apps ----------------------------------------------------------------

-- A terminal reads Ctrl+C, Ctrl+Z, Ctrl+S and the like as commands to the
-- program in it, so it gets its own shortcut or nothing at all. Where terminals
-- differ, terminal_mods is a function that does it for the window.
local function app(mods, key, terminal_mods, terminal_key)
  return function()
    local window = hl.get_active_window()
    if not tagged(window, "terminal") then
      send(mods, key)
    elseif type(terminal_mods) == "function" then
      terminal_mods(window)
    elseif terminal_mods then
      send(terminal_mods, terminal_key or key)
    end
  end
end

-- Ctrl+Shift and a key, by the kind of terminal, or a table with other
-- modifiers. "close" closes the window, and false means that the terminal cannot
-- do it.
local FOOT = { foot = true, footclient = true, ["org.codeberg.dnkl.foot"] = true }
local function in_terminal(keys)
  return function(window)
    local key = keys[FOOT[window.class] and "foot" or window.class]
    if key == nil then key = keys.other end
    if key == "close" then
      hl.dispatch(hl.dsp.window.close({ window = window }))
    elseif type(key) == "table" then
      send(key[1], key[2])
    elseif key then
      send("CTRL SHIFT", key)
    end
  end
end

actions["app.copy"] = app("CTRL", "C", "CTRL SHIFT")
actions["app.paste"] = app("CTRL", "V", "CTRL SHIFT")
-- Browsers and office apps know it; a terminal never pastes anything else.
actions["app.paste-plain"] = app("CTRL SHIFT", "V", "CTRL SHIFT")
actions["app.cut"] = app("CTRL", "X")
actions["app.undo"] = app("CTRL", "Z")
actions["app.redo"] = app("CTRL SHIFT", "Z")
actions["app.select-all"] = app("CTRL", "A")
actions["app.find"] = app("CTRL", "F", in_terminal({ foot = "R", other = "F" }))
actions["app.find-next"] = app("CTRL", "G")
actions["app.find-previous"] = app("CTRL SHIFT", "G")
actions["app.save"] = app("CTRL", "S")
actions["app.save-as"] = app("CTRL SHIFT", "S")
actions["app.print"] = app("CTRL", "P")
actions["app.new"] = app("CTRL", "N", in_terminal({ other = "N" }))
actions["app.open"] = app("CTRL", "O")
actions["app.reload"] = app("CTRL", "R")
-- foot has no tabs: New tab opens a window instead.
actions["tab.new"] = app("CTRL", "T", in_terminal({ foot = "N", other = "T" }))
actions["tab.reopen"] = function()
  if tagged(hl.get_active_window(), "tabs") then send("CTRL SHIFT", "T") end
end
actions["tab.right"] = app("CTRL", "Page_Down",
  in_terminal({ foot = false, other = { "CTRL", "Page_Down" } }))
actions["tab.left"] = app("CTRL", "Page_Up",
  in_terminal({ foot = false, other = { "CTRL", "Page_Up" } }))
-- Ctrl+W means something else, or nothing, in an app without tabs.
local close_terminal = in_terminal({ foot = "close", other = "W" })
actions["tab.close"] = function()
  local window = hl.get_active_window()
  if tagged(window, "terminal") then
    close_terminal(window)
  elseif tagged(window, "tabs") or tagged(window, "files") then
    send("CTRL", "W")
  else
    hl.dispatch(hl.dsp.window.close())
  end
end
-- The keypad's plus and minus, because "+" needs Shift on many layouts.
actions["zoom.in"] = app("CTRL", "KP_Add", "CTRL")
actions["zoom.out"] = app("CTRL", "KP_Subtract", "CTRL")
actions["zoom.reset"] = app("CTRL", "code:19", "CTRL")

-- The shell in the terminal does it: these are the keys of bash and zsh.
actions["terminal.clear"] = function()
  if tagged(hl.get_active_window(), "terminal") then send("CTRL ALT", "L") end
end
actions["app.address"] = app("CTRL", "L", "CTRL")
actions["app.new-other"] = app("CTRL SHIFT", "N")
actions["nav.back"] = app("ALT", "Left")
actions["nav.forward"] = app("ALT", "Right")

-- Something else in a file manager, where there is no text most of the time.
local function files_or(mods, key, other)
  return function()
    if tagged(hl.get_active_window(), "files") then send(mods, key) else other() end
  end
end

actions["files.hidden"] = files_or("CTRL", "H", function() end)
actions["files.trash"] = files_or("", "Delete", function()
  if tagged(hl.get_active_window(), "terminal") then
    send("CTRL", "U")
  else
    send("SHIFT", "Home", function() send("", "BackSpace") end)
  end
end)

-- --- text -------------------------------------------------------------------

actions["text.bold"] = app("CTRL", "B")
actions["text.italic"] = files_or("ALT", "Return", app("CTRL", "I"))
actions["text.underline"] = app("CTRL", "U")

-- Option on a Mac is Ctrl elsewhere, but Alt in a terminal, where the shell
-- knows it. Alt+Shift+Home and +End are free in terminals; with Shift alone
-- some scroll. See config/zsh/zshrc for the other end.
for name, key in pairs({ left = "Left", right = "Right" }) do
  actions["text.word-" .. name] = app("CTRL", key, "ALT")
  actions["select.word-" .. name] = app("CTRL SHIFT", key, "ALT SHIFT")
end
for name, key in pairs({ start = "Home", ["end"] = "End" }) do
  actions["text.line-" .. name] = app("", key, "")
  actions["select.line-" .. name] = app("SHIFT", key, "ALT SHIFT")
end
actions["text.top"] = files_or("ALT", "Up", app("CTRL", "Home"))
actions["text.bottom"] = files_or("", "Return", app("CTRL", "End"))
actions["select.top"] = app("CTRL SHIFT", "Home")
actions["select.bottom"] = app("CTRL SHIFT", "End")
actions["delete.word-left"] = app("CTRL", "BackSpace", "ALT")
actions["delete.word-right"] = app("CTRL", "Delete", "ALT")

-- --- whole apps -------------------------------------------------------------

-- Windows of the active app, always in the same order.
local function siblings()
  local active = hl.get_active_window()
  if not active then return {}, nil end
  local windows = hl.get_windows({ class = active.class })
  table.sort(windows, function(a, b) return a.address < b.address end)
  return windows, active
end

actions["app.quit"] = function()
  for _, window in ipairs((siblings())) do
    hl.dispatch(hl.dsp.window.close({ window = window }))
  end
end

-- --- windows ----------------------------------------------------------------

actions["window.close"] = dispatch(hl.dsp.window.close())
actions["window.maximize"] = dispatch(hl.dsp.window.fullscreen({ mode = "maximized" }))
actions["window.fullscreen"] = dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen" }))
actions["window.float"] = dispatch(hl.dsp.window.float({ action = "toggle" }))
actions["window.split"] = dispatch(hl.dsp.layout("togglesplit"))
actions["window.drag"] = hl.dsp.window.drag()
actions["window.drag-size"] = hl.dsp.window.resize()

local function cycle(next)
  return function()
    hl.dispatch(hl.dsp.window.cycle_next({ next = next }))
    hl.dispatch(hl.dsp.window.bring_to_top())
  end
end

-- The shell lists the windows while the key stays down, and goes to the chosen
-- one when it is let go. Without the shell the next window comes at once.
local switching = nil
-- Ctrl, Alt and Super on either side. The numbers are those of the keys, so
-- they hold with Super and Alt swapped, too.
local HELD = { [37] = true, [105] = true, [64] = true, [108] = true, [133] = true, [134] = true }

local function tell(what) hl.dispatch(hl.dsp.global("tom:switcher-" .. what)) end

local function switch(next)
  local directly = cycle(next)
  return function()
    if #hl.get_layers({ namespace = "tom-bar" }) == 0 then return directly() end
    tell(next and "next" or "previous")
    switching = switching or hl.on("input.keyboard.key", function(key, _, state)
      if state ~= 0 or not HELD[key] or not switching then return end
      switching:remove()
      switching = nil
      tell("done")
    end)
  end
end

actions["window.next"] = switch(true)
actions["window.previous"] = switch(false)

local MINIMIZED = "special:minimized"
local last_workspace

local function is_minimized(window)
  return window.workspace ~= nil and window.workspace.name == MINIMIZED
end

local function is_special(workspace)
  return workspace ~= nil and tostring(workspace.name or ""):match("^special:") ~= nil
end

local function cycle_app(step)
  return function()
    local windows, active = siblings()
    local shown, at = {}, nil
    for _, window in ipairs(windows) do
      if not is_minimized(window) then
        shown[#shown + 1] = window
        if window.address == active.address then at = #shown end
      end
    end
    if at and #shown > 1 then
      hl.dispatch(hl.dsp.focus({ window = shown[(at - 1 + step) % #shown + 1] }))
      hl.dispatch(hl.dsp.window.bring_to_top())
    end
  end
end

actions["window.next-same-app"] = cycle_app(1)
actions["window.previous-same-app"] = cycle_app(-1)

for _, direction in ipairs({ "left", "right", "up", "down" }) do
  actions["window.move-" .. direction] = dispatch(hl.dsp.window.move({ direction = direction }))
  actions["window.display-" .. direction] = dispatch(hl.dsp.window.move({ monitor = direction:sub(1, 1) }))
  actions["window.group-" .. direction] = dispatch(hl.dsp.window.move({ into_group = direction:sub(1, 1) }))
  actions["focus." .. direction] = dispatch(hl.dsp.focus({ direction = direction }))
end

actions["focus.display-next"] = dispatch(hl.dsp.focus({ monitor = "+1" }))
actions["focus.display-previous"] = dispatch(hl.dsp.focus({ monitor = "-1" }))

-- Windows in one place, with tabs to switch.
actions["window.group"] = dispatch(hl.dsp.group.toggle())
actions["window.group-next"] = dispatch(hl.dsp.group.next())
actions["window.group-previous"] = dispatch(hl.dsp.group.prev())
actions["window.group-leave"] = dispatch(hl.dsp.window.move({ out_of_group = true }))

local function resize(x, y)
  return dispatch(hl.dsp.window.resize({ x = x, y = y, relative = true }))
end

actions["size.narrower"] = resize(-40, 0)
actions["size.wider"] = resize(40, 0)
actions["size.shorter"] = resize(0, -40)
actions["size.taller"] = resize(0, 40)

-- Hyprland has no minimized state. Such windows wait on a
-- special workspace that nothing shows.
local function minimize(window)
  if window and not is_minimized(window) then
    hl.dispatch(hl.dsp.window.move({ workspace = MINIMIZED, follow = false, window = window }))
  end
end

local function restore(window)
  local workspace = hl.get_active_workspace()
  if is_special(workspace) then workspace = last_workspace end
  if not workspace then return end
  hl.dispatch(hl.dsp.window.move({ workspace = workspace, follow = false, window = window }))
  hl.dispatch(hl.dsp.focus({ window = window }))
end

actions["window.minimize"] = function() minimize(hl.get_active_window()) end

actions["window.restore"] = function()
  local last
  for _, window in ipairs(hl.get_windows()) do
    if is_minimized(window) and (not last or window.focus_history_id < last.focus_history_id) then last = window end
  end
  if last then restore(last) end
end

-- Hidden windows are minimized ones. Only those in sight: the others would come
-- back to this workspace instead of their own.
local function hide(others)
  return function()
    local active = hl.get_active_window()
    if not active or not active.workspace then return end
    local windows = {}
    for _, window in ipairs(hl.get_windows()) do
      if window.workspace and window.workspace.name == active.workspace.name
        and (window.class == active.class) ~= others then windows[#windows + 1] = window end
    end
    for _, window in ipairs(windows) do minimize(window) end
  end
end

actions["app.hide"] = hide(false)
actions["app.hide-others"] = hide(true)
-- The pointer becomes a skull; Escape or a right click cancels.
actions["app.force-quit"] = function() hl.exec_cmd("hyprctl kill") end

-- The minimize button of an app, and a click on the app in the dock.
hl.on("window.minimize", function(window, minimized)
  if minimized then minimize(window) end
end)
hl.on("window.active", function(window)
  if window and is_minimized(window) then restore(window) end
end)

-- --- workspaces -------------------------------------------------------------

for number = 1, 9 do
  actions["workspace.show." .. number] = dispatch(hl.dsp.focus({ workspace = number }))
  actions["workspace.send." .. number] = dispatch(hl.dsp.window.move({ workspace = number }))
  actions["workspace.here." .. number] = dispatch(hl.dsp.focus({ workspace = number }))
end

-- Three letter workspaces. They live on workspaces 1-3 so the compositor
-- keeps one stable identity per workspace; the shell shows them as W/E/R.
local LETTER_WORKSPACES = { work = 1, entertain = 2, random = 3 }
for name, number in pairs(LETTER_WORKSPACES) do
  actions["workspace.show." .. name] = dispatch(hl.dsp.focus({ workspace = number }))
  actions["workspace.send." .. name] = dispatch(hl.dsp.window.move({ workspace = number }))
  actions["workspace.here." .. name] = dispatch(hl.dsp.focus({ workspace = number }))
end

-- Alt+Tab returns to the workspace that was active before this one.
local current_workspace, previous_workspace
hl.on("workspace.active", function(workspace)
  if not workspace then return end
  if not is_special(workspace) then last_workspace = workspace end
  if current_workspace and workspace.id ~= current_workspace then previous_workspace = current_workspace end
  current_workspace = workspace.id
end)
actions["workspace.back"] = function()
  if previous_workspace and previous_workspace ~= current_workspace then
    hl.dispatch(hl.dsp.focus({ workspace = previous_workspace }))
  end
end
-- On its own, because its key is 0.
actions["workspace.show-tenth"] = dispatch(hl.dsp.focus({ workspace = 10 }))
actions["workspace.send-tenth"] = dispatch(hl.dsp.window.move({ workspace = 10 }))

-- A workspace that appears over the others.
local SCRATCHPAD = "scratchpad"
actions["workspace.scratchpad"] = dispatch(hl.dsp.workspace.toggle_special(SCRATCHPAD))
actions["workspace.send-scratchpad"] = function()
  local window, workspace = hl.get_active_window(), hl.get_active_workspace()
  if not window then return end
  if window.workspace and window.workspace.name == "special:" .. SCRATCHPAD then
    if workspace then hl.dispatch(hl.dsp.window.move({ workspace = workspace, window = window })) end
  else
    hl.dispatch(hl.dsp.window.move({ workspace = "special:" .. SCRATCHPAD, follow = false, window = window }))
  end
end
actions["workspace.next"] = dispatch(hl.dsp.focus({ workspace = "r+1" }))
actions["workspace.previous"] = dispatch(hl.dsp.focus({ workspace = "r-1" }))

-- Go to an empty workspace, and back from it.
local covered
actions["desktop.show"] = function()
  local workspace = hl.get_active_workspace()
  if workspace and workspace.windows == 0 and covered then
    hl.dispatch(hl.dsp.focus({ workspace = covered }))
    covered = nil
  elseif workspace and workspace.windows > 0 then
    covered = workspace.id
    hl.dispatch(hl.dsp.focus({ workspace = "empty" }))
  end
end

-- --- desktop ----------------------------------------------------------------

actions["shell.search"] = shell("toggle search")
actions["shell.menu"] = shell("toggle menu")
actions["shell.overview"] = shell("toggle overview")
actions["shell.dock"] = shell("toggle dock")
hl.gesture({ fingers = 3, direction = "up", action = actions["shell.overview"] })
actions["shell.action-center"] = shell("toggle action-center")
actions["shell.shortcuts"] = shell("toggle shortcuts")
actions["shell.emoji"] = shell("toggle emoji")
actions["shell.clipboard"] = shell("toggle clipboard")
actions["screenshot.options"] = shell("toggle capture")
actions["files.empty-trash"] = shell("run trash.empty")
actions["shell.settings"] = shell("settings ''")

-- With nothing to switch to, the key belongs to the app, as on a Mac.
actions["input.next"] = function()
  local layouts = hl.get_config("input.kb_layout")
  if (type(layouts) == "string" and layouts:find(",", 1, true)) or installed("fcitx5-remote") then
    hl.exec_cmd("bash " .. tom.quote(tom.path .. "/config/hypr/input-source.sh"))
  else
    send("CTRL", "space")
  end
end

-- The terminal chosen in Settings, or one that is installed. The key is read by a
-- pattern, because Lua has no JSON.
local function terminal()
  local file = io.open(tom.config_home .. "/tom/shell.json", "r")
  local text = file and file:read("*a") or ""
  if file then file:close() end
  local chosen = text:match('"terminal"%s*:%s*"([%w%._/+-]+)"') or "foot"
  for _, program in ipairs({ chosen, "foot" }) do
    if installed(program) then return program end
  end
  return chosen
end

actions["open.terminal"] = function() run(terminal(), "")() end
actions["open.files"] = run("xdg-open", '"$HOME"')
actions["open.browser"] = run("gtk-launch", '"$(xdg-settings get default-web-browser)"')

local function screenshot(mode, copy)
  return function()
    local monitor = hl.get_active_monitor()
    hl.exec_cmd("bash " .. tom.quote(tom.path .. "/config/hypr/screenshot.sh") .. " " .. mode
      .. " " .. tom.quote(monitor and monitor.name or "") .. (copy and " copy" or ""))
  end
end

actions["screenshot.screen"] = screenshot("screen")
actions["screenshot.region"] = screenshot("region")
actions["screenshot.copy-screen"] = screenshot("screen", true)
actions["screenshot.copy-region"] = screenshot("region", true)

-- --- session ----------------------------------------------------------------

-- Never fail in silence: someone would walk away from an open session.
actions["session.lock"] = function()
  if installed("quickshell") then
    hl.exec_cmd(tom.quote(tom.path .. "/bin/tom") .. " lock || hyprctl notify 3 10000 0 'The screen is NOT locked. The desktop shell did not answer.'")
  else
    tom.notice("The screen is NOT locked: the lock screen needs quickshell.")
  end
end
actions["session.logout"] = shell("run session.logout")

-- --- sound, screen and media ------------------------------------------------

-- Changes the light of the screen or keyboard, then has the shell show it.
local function light(arguments, kind)
  local show = "quickshell ipc -p " .. tom.quote(tom.path .. "/shell") .. " call shell osd " .. kind
  return run("brightnessctl", arguments .. " && " .. show)
end

actions["sound.up"] = run("wpctl", "set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+")
actions["sound.down"] = run("wpctl", "set-volume @DEFAULT_AUDIO_SINK@ 5%-")
actions["sound.mute"] = run("wpctl", "set-mute @DEFAULT_AUDIO_SINK@ toggle")
actions["sound.mute-microphone"] = run("wpctl", "set-mute @DEFAULT_AUDIO_SOURCE@ toggle")
actions["screen.brighter"] = light("-e4 -n2 set 5%+", "brightness")
actions["screen.dimmer"] = light("-e4 -n2 set 5%-", "brightness")
for name, step in pairs({ ["sound.up-fine"] = "-l 1 @DEFAULT_AUDIO_SINK@ 1%+", ["sound.down-fine"] = "@DEFAULT_AUDIO_SINK@ 1%-" }) do
  actions[name] = run("wpctl", "set-volume " .. step)
end
actions["screen.brighter-fine"] = light("-e4 -n2 set 1%+", "brightness")
actions["screen.dimmer-fine"] = light("-e4 -n2 set 1%-", "brightness")
actions["sound.output"] = shell("sound next-output")
-- The keyboard's light, on whatever chip it is.
local KEYBOARD_LIGHT = "--class=leds --device='*kbd_backlight*' "
actions["keyboard.brighter"] = light(KEYBOARD_LIGHT .. "set 10%+", "keyboard-light")
actions["keyboard.dimmer"] = light(KEYBOARD_LIGHT .. "set 10%-", "keyboard-light")
actions["keyboard.light"] = function()
  light(KEYBOARD_LIGHT .. 'set "$([ "$(brightnessctl ' .. KEYBOARD_LIGHT .. 'get)" = 0 ] && echo 50% || echo 0)"', "keyboard-light")()
end
actions["media.play"] = shell("media play")
actions["media.next"] = shell("media next")
actions["media.previous"] = shell("media previous")

for _, what in ipairs({ "toggle", "on", "off" }) do
  actions["touchpad." .. what] = function()
    hl.exec_cmd("bash " .. tom.quote(tom.path .. "/config/hypr/touchpad.sh") .. " " .. what)
  end
end
-- One that was turned off stays off when the configuration is loaded again.
local off = io.open((os.getenv("XDG_RUNTIME_DIR") or "") .. "/tom-touchpad-off", "r")
if off then
  local name = off:read("*l")
  off:close()
  if name and name ~= "" then hl.device({ name = name, enabled = false }) end
end

-- While windows are switched, some shortcuts are about the switcher.
for id, what in pairs({
  ["window.next-same-app"] = "inside", ["window.previous-same-app"] = "inside-previous",
  ["app.quit"] = "quit", ["window.close"] = "close", ["shell.menu"] = "cancel",
}) do
  local otherwise = actions[id]
  actions[id] = function()
    if switching then tell(what) else otherwise() end
  end
end

-- --- binding ----------------------------------------------------------------

function tom.bind(keys, action, description, options)
  local handler = actions[action]
  if not handler then error("tom.bind: unknown action: " .. tostring(action), 2) end
  options = options or {}
  options.description = description
  return hl.bind(keys, handler, options)
end
