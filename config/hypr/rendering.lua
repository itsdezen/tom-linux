-- Without a graphics driver the CPU draws every frame: no animations, blur or
-- shadows then. This loads after the style and before
-- ~/.config/hypr/looknfeel.lua, which can turn any of it on again.

if tom.software_rendering() then
  hl.config({
    animations = { enabled = false },
    decoration = { blur = { enabled = false }, shadow = { enabled = false } },
  })
end
