-- What starts with the session.

hl.on("hyprland.start", function()
  -- X11 apps are not scaled, so that they stay sharp; GTK can draw them larger
  -- itself, by whole numbers. The least dense display decides. A value from
  -- ~/.config/hypr is in the environment already.
  if not os.getenv("GDK_SCALE") then
    local scale
    for _, monitor in ipairs(hl.get_monitors()) do
      if not monitor.is_mirror then scale = math.min(scale or monitor.scale, monitor.scale) end
    end
    if scale and scale >= 1.5 then hl.env("GDK_SCALE", tostring(math.floor(scale + 0.5))) end
  end
  -- Portals and user services need to know the session.
  hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE TOM_PATH")
  local shell = "bash " .. tom.quote(tom.path .. "/config/hypr/shell.sh")
  if tom.exists(tom.state_home .. "/tom/current/style/skin.json") then
    hl.exec_cmd(shell)
  else
    -- A new user has no generated theme, style and settings yet, and after an
    -- update some may be missing. The shell comes
    -- after them, from Hyprland again: it needs the variables of the theme, and
    -- the first window would be placed while the configuration loads again.
    local start = tom.quote(("hl.dsp.exec_cmd(%q)"):format(shell))
    hl.exec_cmd(tom.quote(tom.path .. "/bin/tom") .. " settings apply; "
      .. '[ "$(hyprctl dispatch ' .. start .. ')" = ok ] || ' .. shell)
  end
  hl.exec_cmd("bash " .. tom.quote(tom.path .. "/config/hypr/input-method.sh"))
  hl.exec_cmd("bash " .. tom.quote(tom.path .. "/config/hypr/software-rendering.sh"))
  -- The speaker tuning of the few laptops that have one.
  hl.exec_cmd(tom.quote(tom.path .. "/bin/tom-audio-tuning") .. " login")
end)
