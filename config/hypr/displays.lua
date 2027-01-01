-- The resolution and size of every display: what was chosen in Settings, or
-- one that makes text readable. A rule in your own ~/.config/hypr wins, for all
-- displays (output = "") or for the one it names. See docs/architecture.md.

local sizes = require("config.hypr.display-sizes")
local displays = {}
local own, descriptions = {}, {}
local told = {}

-- Run what may contain the user's own rules, and remember which displays they are for.
function displays.watch(load)
  local monitor = hl.monitor
  hl.monitor = function(rule)
    if type(rule) == "table" and type(rule.output) == "string" then
      local description = rule.output:match("^desc:(.*)")
      if description then descriptions[#descriptions + 1] = description else own[rule.output] = true end
    end
    return monitor(rule)
  end
  local fine, problem = pcall(load)
  hl.monitor = monitor
  if not fine then error(problem, 0) end
end

-- Lines of ~/.config/tom/displays.conf: "output.DP-1 = 2560x1440@144.00, 1.25".
-- tom.display_scale is for all others: the setting displays.scale.
local function chosen()
  local choices = {}
  local file = io.open(tom.config_home .. "/tom/displays.conf", "r")
  if not file then return choices end
  for line in file:lines() do
    local name, mode, size = line:match("^%s*output%.([^=%s]+)%s*=%s*([%w@.]+)%s*,%s*([%d.]+)")
    if name and tonumber(size) then choices[name] = { mode = mode, scale = tonumber(size) } end
  end
  file:close()
  return choices
end

-- While Hyprland starts it has no displays yet, but the kernel knows them.
local function connected()
  local found = {}
  local pipe = io.popen and io.popen([[
    for dir in "${TOM_DRM_PATH:-/sys/class/drm}"/card*-*; do
      read -r state <"$dir/status" && [ "$state" = connected ] || continue
      echo "display ${dir##*/}"
      while read -r mode; do echo "mode $mode"; done <"$dir/modes"
      echo "size $(od -An -tu1 -j21 -N2 "$dir/edid")"
    done 2>/dev/null]], "r")
  if not pipe then return found end
  for line in pipe:lines() do
    local name, mode = line:match("^display card%d+%-(.+)"), sizes.mode(line:match("^mode (.*)"))
    local width, height = line:match("^size%s+(%d+)%s+(%d+)")
    local last = found[#found]
    if name then
      found[#found + 1] = { name = name, modes = {} }
    elseif mode and last then
      last.modes[#last.modes + 1] = mode
      if not last.width then last.width, last.height = mode.width, mode.height end
    elseif width and last then
      last.mm_width, last.mm_height = tonumber(width) * 10, tonumber(height) * 10
    end
  end
  pipe:close()
  return found
end

local function running()
  local found = {}
  for _, monitor in ipairs(hl.get_monitors() or {}) do
    local display = { name = monitor.name, description = monitor.description, modes = monitor.available_modes or {},
      width = monitor.width, height = monitor.height, mm_width = monitor.physical_width, mm_height = monitor.physical_height }
    -- Without a mark the first one is the display's own.
    local best = display.modes[1]
    for _, mode in ipairs(display.modes) do if mode.preferred then best = mode break end end
    if best then display.width, display.height = best.width, best.height end
    found[#found + 1] = display
  end
  return found
end

local function theirs(display)
  if own[""] or own[display.name] then return true end
  for _, description in ipairs(descriptions) do
    -- Not known yet, so a rule must not get in the way of theirs.
    if not display.description or display.description:sub(1, #description) == description then return true end
  end
  return false
end

function displays.apply()
  local choices = chosen()
  local found = running()
  if #found == 0 then found = connected() end
  for _, display in ipairs(found) do
    if display.width and display.height and display.width > 0 and display.height > 0 and not theirs(display) then
      local mode, k = sizes.rule(display, choices[display.name], tom.display_scale)
      local rule = mode .. " " .. k
      if told[display.name] ~= rule then
        told[display.name] = rule
        hl.monitor({ output = display.name, mode = mode, position = "auto", scale = k / 120 })
      end
    end
  end
end

hl.on("monitor.added", displays.apply)

return displays
