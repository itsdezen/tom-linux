-- Keep Tom's shortcuts working with every keyboard layout. Hyprland looks keys
-- up in the first layout, whichever is active, so with a first layout that has
-- no Latin letters Super + C would never match. English (US) then goes first;
-- Ctrl + Space switches to the other one.
--
-- This runs after the layout from the installation and from Settings, and before
-- your own files.

local NON_LATIN = " af am ara bd bg by et ge gr il in iq ir kg kh kz la lk mk mm mn mv np rs ru sy th tj ua "
-- Russian phonetic and Cherokee are variants of us.
local NON_LATIN_US = " chr rus "

local function option(name)
  local value = hl.get_config("input." .. name)
  if type(value) ~= "string" or value:lower() == "[[empty]]" then return "" end
  return value
end

local function split(text)
  local found = {}
  for part in (text .. ","):gmatch("([^,]*),") do found[#found + 1] = part end
  return found
end

local function latin(layout, variant)
  if layout == "us" then return not NON_LATIN_US:find(" " .. variant .. " ", 1, true) end
  if layout == "rs" and variant:match("^latin") and not variant:match("^latinunicode") then return true end
  return not NON_LATIN:find(" " .. layout .. " ", 1, true)
end

local layouts = split(option("kb_layout"))
-- Variants belong to layouts by position, and the list may be shorter.
local variants = split(option("kb_variant"))
for index = 1, #layouts do variants[index] = variants[index] or "" end

if not latin(layouts[1], variants[1]) then
  local variant = ""
  for index, layout in ipairs(layouts) do
    if layout == "us" and latin(layout, variants[index]) then
      variant = variants[index]
      table.remove(layouts, index)
      table.remove(variants, index)
      break
    end
  end
  table.insert(layouts, 1, "us")
  table.insert(variants, 1, variant)
  -- XKB takes four layouts and would drop all of them for a fifth.
  layouts[5], variants[5] = nil, nil
  hl.config({ input = {
    kb_layout = table.concat(layouts, ","),
    kb_variant = (table.concat(variants, ","):gsub("^,+$", "")),
  } })
end
