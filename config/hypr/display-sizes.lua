-- The sizes a display can be used at. A scale is kept as k of 120ths, because
-- Hyprland takes only those that leave whole pixels: both sides of the picture
-- times 120 have to be multiples of k. Others would be refused with a message.
--
-- displays.lua uses this when a session starts. `tom display` runs it as a
-- program that reads displays from standard input; see the end.

local sizes = {}

-- What to offer, as far as it fits: 100%, 120%, 125%, ... 300%.
local OFFERED = { 120, 144, 150, 160, 180, 192, 200, 216, 240, 288, 300, 320, 360 }

local function short(display) return math.min(display.width, display.height) end

function sizes.fits(width, height, k)
  return k >= 60 and width * 120 % k == 0 and height * 120 % k == 0
end

-- The scale that fits and is closest to the wanted one, or 1.
function sizes.nearest(width, height, scale)
  local wanted = math.floor(scale * 120 + 0.5)
  for off = 0, 31 do
    if sizes.fits(width, height, wanted + off) then return wanted + off end
    if sizes.fits(width, height, wanted - off) then return wanted - off end
  end
  return 120
end

-- Pixels per inch, or nil if the display does not say a size that can be true.
function sizes.density(display)
  local mm = display.mm_width or 0
  if mm < 100 then return nil end
  local density = math.max(display.width, display.height) / (math.max(mm, display.mm_height or 0) / 25.4)
  return density > 40 and density < 600 and density or nil
end

-- The scale for a display nobody has chosen one for. Text gets the size it has
-- on a common display, about 100 to 130 pixels per inch.
function sizes.automatic(display)
  local pixels, density = short(display), sizes.density(display) or 0
  local scale = 1
  if display.name:match("^Virtual") or display.name:match("^HEADLESS") or display.name:match("^WL%-") or display.name:match("^X11") then
    scale = 1
  elseif pixels >= 4000 then scale = 3
  elseif pixels >= 2000 or (pixels >= 1700 and density >= 200) then scale = 2
  elseif pixels >= 1700 or (pixels >= 1400 and density >= 144) then scale = 1.5
  elseif pixels >= 1400 then scale = 1.25
  end
  return sizes.nearest(display.width, display.height, scale)
end

-- "2560x1440@59.95" as numbers.
function sizes.mode(text)
  local width, height, rate = tostring(text):match("^(%d+)x(%d+)@?([%d.]*)")
  if not width then return nil end
  return { width = tonumber(width), height = tonumber(height), rate = tonumber(rate) or 0 }
end

-- What Hyprland is told for a display: a mode it has and a scale that fits it.
-- `choice` is { mode, scale } or nil, `scale` one for all displays without a choice.
function sizes.rule(display, choice, scale)
  local mode = choice and sizes.mode(choice.mode)
  if mode then
    local known = #display.modes == 0
    for _, each in ipairs(display.modes) do
      if each.width == mode.width and each.height == mode.height then known = true end
    end
    if known then return choice.mode, sizes.nearest(mode.width, mode.height, choice.scale) end
    choice = nil
  end
  scale = choice and choice.scale or scale
  return "preferred", scale and sizes.nearest(display.width, display.height, scale) or sizes.automatic(display)
end

-- The scales to offer for a display at its own resolution, from the most room to
-- the largest text. Neighbours that look the same are left out.
function sizes.offered(display, always)
  local found, last = {}, nil
  local needed = { [120] = true }
  for _, k in ipairs(always) do needed[k] = true end
  local all = {}
  for _, k in ipairs(OFFERED) do all[#all + 1] = k end
  for k in pairs(needed) do
    local there = false
    for _, each in ipairs(all) do there = there or each == k end
    if not there then all[#all + 1] = k end
  end
  table.sort(all)
  for _, k in ipairs(all) do
    local room = short(display) * 120 / k >= 600 and math.max(display.width, display.height) * 120 / k >= 960
    if sizes.fits(display.width, display.height, k) and (needed[k] or (room and (not last or k / last >= 1.06))) then
      found[#found + 1] = k
      last = k
    end
  end
  return found
end

-- --- as a program --------------------------------------------------------------
-- One display per line, with tabs: name, width and height of its own resolution,
-- the same in mm, its modes, the chosen mode and scale, the scale for all.
-- One JSON object per line comes back.

local function number(k) return (("%.6f"):format(k / 120):gsub("%.?0+$", "")) end

local function list(display, choice, scale)
  local function mode(each) return ("%dx%d@%.2f"):format(each.width, each.height, each.rate) end
  local current, k = sizes.rule(display, choice, scale)
  local chosen = sizes.mode(current)
  local own = not chosen or (chosen.width == display.width and chosen.height == display.height)
  local automatic = sizes.automatic(display)
  local lines, rates, others, seen = {}, {}, {}, {}

  local function add(name, k, width, height, native)
    lines[#lines + 1] = ('{"mode":"%s","scale":"%s","width":%d,"height":%d,"native":%s,"automatic":%s}'):format(
      name, number(k), width * 120 / k, height * 120 / k, tostring(native), tostring(native and k == automatic))
  end
  for _, each in ipairs(sizes.offered(display, own and { automatic, k } or { automatic })) do
    add(own and current or "preferred", each, display.width, display.height, true)
  end

  local width, height = own and display.width or chosen.width, own and display.height or chosen.height
  for _, each in ipairs(display.modes) do
    local name, size = mode(each), each.width .. "x" .. each.height
    if each.width == width and each.height == height and not seen[name] then
      seen[name] = true
      rates[#rates + 1] = { name = name, rate = each.rate }
    end
    local other = others[size]
    if not other and (each.width ~= display.width or each.height ~= display.height) and each.width >= 800 and each.height >= 600 then
      others[size], others[#others + 1] = each, each
    elseif other and each.rate > other.rate then
      other.rate = each.rate
    end
  end
  table.sort(others, function(a, b) return a.width * a.height > b.width * b.height or (a.width * a.height == b.width * b.height and a.width > b.width) end)
  for _, each in ipairs(others) do
    local same = not own and each.width == width and each.height == height
    add(same and current or mode(each), same and k or 120, each.width, each.height, false)
  end
  table.sort(rates, function(a, b) return a.rate > b.rate end)
  for at, each in ipairs(rates) do rates[at] = ('{"mode":"%s","rate":%.2f}'):format(each.name, each.rate) end

  return ('{"mode":"%s","scale":"%s","automatic":"%s","sizes":[%s],"rates":[%s]}'):format(
    current, number(k), number(automatic), table.concat(lines, ","), table.concat(rates, ","))
end

if arg and arg[0] and arg[0]:match("display%-sizes%.lua$") then
  for line in io.lines() do
    local part = {}
    for text in (line .. "\t"):gmatch("([^\t]*)\t") do part[#part + 1] = text end
    local display = { name = part[1], width = tonumber(part[2]), height = tonumber(part[3]),
      mm_width = tonumber(part[4]), mm_height = tonumber(part[5]), modes = {} }
    for text in part[6]:gmatch("%S+") do display.modes[#display.modes + 1] = sizes.mode(text) end
    local scale = tonumber(part[8])
    print(list(display, scale and { mode = part[7], scale = scale } or nil, tonumber(part[9])))
  end
end

return sizes
