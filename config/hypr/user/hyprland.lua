-- Your Hyprland configuration. Tom's defaults come first; updates improve them
-- without touching this file. See docs/architecture.md.
dofile((os.getenv("TOM_PATH") or "/usr/share/tom") .. "/config/hypr/hyprland.lua")

-- That also loads monitors.lua, input.lua, looknfeel.lua, bindings.lua and
-- autostart.lua from this directory. Put anything else below.
-- https://wiki.hypr.land/Configuring/
