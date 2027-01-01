-- Hyprland for the graphical login: displays and keyboard as on the desktop,
-- and nothing to press. greeter.sh starts it.

tom = {
  path = os.getenv("TOM_PATH") or "/usr/share/tom",
  config_home = os.getenv("XDG_CONFIG_HOME") or "",
  state_home = os.getenv("XDG_STATE_HOME") or "",
}

function tom.exists(path)
  local file = io.open(path, "r")
  if file then file:close() end
  return file ~= nil
end

package.path = tom.path .. "/?.lua;" .. package.path

require("config.hypr.environment")
require("config.hypr.monitors")
require("config.hypr.input")
require("config.hypr.super")
require("config.hypr.displays").apply()

hl.config({
  animations = { enabled = false },
  misc = {
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    disable_watchdog_warning = true,
    background_color = "rgb(16161a)",
  },
  ecosystem = { no_update_news = true, no_donation_nag = true },
})

hl.on("hyprland.start", function()
  hl.exec_cmd("bash '" .. tom.path:gsub("'", "'\\''") .. "/config/hypr/greeter.sh' ask")
end)
