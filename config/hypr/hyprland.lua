-- Tom's Hyprland configuration. ~/.config/hypr/hyprland.lua loads this file;
-- see docs/architecture.md. Do not edit it: updates replace it. Your own files in
-- ~/.config/hypr load after it and win.
--
-- The layout (package.path, defaults first, then small user files) follows

local function setting(name, fallback)
  local value = os.getenv(name)
  return value and value:sub(1, 1) == "/" and value or fallback
end

local home = os.getenv("HOME") or ""
tom = {
  path = setting("TOM_PATH", "/usr/share/tom"),
  config_home = setting("XDG_CONFIG_HOME", home .. "/.config"),
  state_home = setting("XDG_STATE_HOME", home .. "/.local/state"),
}

function tom.exists(path)
  local file = io.open(path, "r")
  if file then file:close() end
  return file ~= nil
end

-- Whether the CPU draws this session. software-rendering.sh finds out and leaves
-- the mark.
function tom.software_rendering()
  local runtime, session = os.getenv("XDG_RUNTIME_DIR"), os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
  return runtime ~= nil and session ~= nil and tom.exists(runtime .. "/hypr/" .. session .. "/tom-software-rendering")
end

-- Hyprland watches every file that is loaded with require().
package.path = table.concat({
  tom.path .. "/?.lua",
  tom.state_home .. "/?.lua",
  tom.config_home .. "/?.lua",
  package.path,
}, ";")

-- Load a module that may not exist. Errors inside it are reported as usual.
function tom.optional(module)
  if not package.searchpath(module, package.path) then return false end
  require(module)
  return true
end

-- 1. Tom's defaults.
require("config.hypr.environment")
require("config.hypr.monitors")
require("config.hypr.input")
require("config.hypr.looknfeel")
require("config.hypr.windows")
require("config.hypr.actions")
require("config.hypr.lid")
require("config.hypr.autostart")

-- 2. What you chose with tom theme, tom style, tom settings and tom keyboard.
tom.optional("tom.current.theme.hyprland")
tom.optional("tom.current.style.hyprland")
tom.optional("tom.current.settings.hyprland")
require("config.hypr.rendering")
require("config.hypr.layouts")
if not tom.optional("tom.current.keybindings.hyprland") then
  require("config.hypr.bindings")
end

-- 3. Your own files in ~/.config/hypr, then the displays they have no rule for.
local displays = require("config.hypr.displays")
displays.watch(function()
  for _, name in ipairs({ "monitors", "input", "looknfeel", "bindings", "autostart" }) do
    tom.optional("hypr." .. name)
  end
end)
displays.apply()

-- 4. The Super position extends the keyboard options, so it comes last.
if not tom.optional("tom.current.keyboard.hyprland") then
  require("config.hypr.super")
end
