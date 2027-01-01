-- Closing the lid locks the screen, unless another display is in use; opening it
-- turns the picture on again, which nothing else does without a key. Whether
-- the computer sleeps is up to logind; see 20-tom-lid.conf.

local function lid(what)
  return function() hl.exec_cmd("bash " .. tom.quote(tom.path .. "/config/hypr/lid.sh") .. " " .. what) end
end

-- What laptops call their lid: ACPI, Apple Silicon, Linux and device
-- tree.
for _, name in ipairs({ "Lid Switch", "Apple SMC power/lid events", "cros_ec_buttons", "gpio-keys" }) do
  hl.bind("switch:on:" .. name, lid("closed"), { locked = true })
  hl.bind("switch:off:" .. name, lid("opened"), { locked = true })
end
hl.on("monitor.removed", lid("display-removed"))
