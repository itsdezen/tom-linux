-- Environment of everything started from the desktop.

hl.env("TOM_PATH", tom.path)

-- Tom's commands, also when they are not linked into /usr/bin.
local bin = tom.path .. "/bin"
local path = os.getenv("PATH") or "/usr/local/bin:/usr/bin"
if not (":" .. path .. ":"):find(":" .. bin .. ":", 1, true) then
  hl.env("PATH", bin .. ":" .. path)
end

hl.env("XDG_CURRENT_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("XDG_SESSION_DESKTOP", "Hyprland")

-- Prefer Wayland, with X11 as the fallback.
hl.env("GDK_BACKEND", "wayland,x11,*")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")

-- Input methods reach Wayland apps through Hyprland; X11 apps have to be told.
if tom.exists("/usr/bin/fcitx5") then
  hl.env("XMODIFIERS", "@im=fcitx")
  hl.env("GTK_IM_MODULE", "fcitx")
  hl.env("QT_IM_MODULE", "fcitx")
  hl.env("SDL_IM_MODULE", "fcitx")
  hl.env("INPUT_METHOD", "fcitx")
end

-- What NVIDIA's own driver needs. The checks read files that do
-- not wake a sleeping card, and are echoed for the reason given below.
if tom.exists(os.getenv("TOM_NVIDIA_VERSION") or "/proc/driver/nvidia/version") then
  -- GTK 4 draws blank windows with Vulkan on some of these machines.
  hl.env("GSK_RENDERER", "gl")
  local checks = {}
  for _, check in ipairs({ "gsp", "without-gsp", "display" }) do
    checks[#checks + 1] = "bash '" .. bin:gsub("'", "'\\''") .. "/tom-hw-nvidia-" .. check .. "' >/dev/null 2>&1 && echo " .. check
  end
  local answers = io.popen(table.concat(checks, "; "))
  local found = {}
  if answers then
    for line in answers:lines() do found[line] = true end
    answers:close()
  end
  if found.gsp or found["without-gsp"] then
    hl.env("NVD_BACKEND", found.gsp and "direct" or "egl")
    -- In a laptop with two graphics chips the other one usually has the
    -- display, and these would break video in browsers.
    if found.display then
      hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
      if found.gsp then hl.env("LIBVA_DRIVER_NAME", "nvidia") end
    end
  end
end

-- Mesa's tiled buffers crash browsers and Electron on AMD graphics from GCN 1 to
-- 4, so apps are offered linear ones there. Hyprland reads this
-- after its configuration. The answer is echoed
-- because Hyprland collects exit statuses before Lua can.
local old_amd = io.popen("( bash " .. "'" .. bin:gsub("'", "'\\''") .. "/tom-hw-amd-gfx6-8' ) >/dev/null 2>&1 && echo yes")
if old_amd then
  if old_amd:read("*l") == "yes" then hl.env("HYPRLAND_EGL_NO_MODIFIERS", "1") end
  old_amd:close()
end

hl.config({
  xwayland = { force_zero_scaling = true },
  ecosystem = { no_update_news = true, no_donation_nag = true },
})
