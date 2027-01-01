-- Put Super next to the space bar, where Command is on a Mac: swap Left Alt and
-- Left Super. This is Tom's default; `tom keyboard super-position win` turns it
-- off. It extends kb_options instead of replacing them, so it loads last.
--
-- Keyboards made for a Mac already have Command there and are left alone. They
-- are found when Hyprland loads its configuration, so after connecting one with
-- a name of its own, run `hyprctl reload`.

local SWAP = "altwin:swap_lalt_lwin"

local options = hl.get_config("input.kb_options")
if type(options) ~= "string" or options:lower() == "[[empty]]" then options = "" end
local plain = {}
for option in options:gmatch("[^,]+") do
  if option ~= SWAP then plain[#plain + 1] = option end
end
plain = table.concat(plain, ",")
hl.config({ input = { kb_options = plain == "" and SWAP or plain .. "," .. SWAP } })

-- Common ones that may be plugged in later. Devices are named as in `hyprctl
-- devices`; every further one of the same name gets a number.
local names = {
  ["apple-inc.-magic-keyboard"] = true,
  ["apple-inc.-magic-keyboard-with-numeric-keypad"] = true,
  ["apple-inc.-apple-keyboard"] = true,
}

-- In a virtual machine on ARM, the keyboard is that of the Mac around it.
local arm = tom.exists("/usr/lib/ld-linux-aarch64.so.1")

local function made_for_mac(vendor, name)
  return vendor == "05ac" or vendor == "004c" or name:match("^Apple ") ~= nil
    or (arm and name:match("^QEMU ") ~= nil)
end

local devices = io.open(os.getenv("TOM_INPUT_DEVICES") or "/proc/bus/input/devices", "r")
if devices then
  local vendor, name = "", ""
  for line in devices:lines() do
    vendor = line:match("^I:.*Vendor=(%x+)") or vendor
    name = line:match('^N: Name="(.*)"') or name
    if line:match("^H:.*kbd") and made_for_mac(vendor, name) then
      names[name:lower():gsub("[ ,]", "-")] = true
    end
  end
  devices:close()
end

for name in pairs(names) do
  for _, suffix in ipairs({ "", "-1", "-2", "-3" }) do
    hl.device({ name = name .. suffix, kb_options = plain })
  end
end
