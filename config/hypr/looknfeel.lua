-- Layout and appearance until a theme and a style have been applied. Those set
-- colors, gaps, borders, rounding, shadow and blur.

hl.config({
  general = {
    layout = "dwindle",
    resize_on_border = true,
    gaps_in = 4,
    gaps_out = 8,
    border_size = 1,
  },
  dwindle = {
    preserve_split = true,
    force_split = 2,
  },
  misc = {
    disable_hyprland_logo = true,
    disable_splash_rendering = true,
    background_color = "rgb(16171c)",
    -- Clicking an app in the dock brings its window to the front.
    focus_on_activate = true,
    -- A restarted shell takes over the lock of the one that stopped. Without
    -- this the session stays locked for good.
    allow_session_lock_restore = true,
  },
  -- The tabs of grouped windows; the theme colors them.
  group = {
    groupbar = { font_size = 12, height = 22, gradients = true, gradient_rounding = 0, indicator_height = 1 },
  },
  cursor = { hide_on_key_press = true },
  binds = { hide_special_on_workspace_change = true },
})

hl.curve("tom", { type = "bezier", points = { { 0.23, 1 }, { 0.32, 1 } } })
hl.animation({ leaf = "global", enabled = true, speed = 5, bezier = "tom" })
hl.animation({ leaf = "windowsIn", enabled = true, speed = 3, bezier = "tom", style = "popin 90%" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 2, bezier = "tom", style = "popin 90%" })
hl.animation({ leaf = "layers", enabled = true, speed = 2, bezier = "tom", style = "fade" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 4, bezier = "tom", style = "slide" })
