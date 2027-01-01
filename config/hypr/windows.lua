-- Window rules every desktop needs. Classes are matched in full.

hl.window_rule({ name = "tom-ignore-maximize", match = { class = ".*" }, suppress_event = "maximize" })

-- Nameless XWayland helper windows would take the focus during a drag.
hl.window_rule({
  name = "tom-xwayland-drag",
  match = { class = "^$", title = "^$", xwayland = true, float = true, fullscreen = false, pin = false },
  no_focus = true,
})

-- Shortcuts treat these differently; see actions.lua. Add your own with
--   hl.window_rule({ match = { class = "my-terminal" }, tag = "+terminal" })
hl.window_rule({
  name = "tom-terminals",
  match = { class = "(foot|footclient|org\\.codeberg\\.dnkl\\.foot)" },
  tag = "+terminal",
})
hl.window_rule({
  name = "tom-file-managers",
  match = { class = "(org\\.gnome\\.Nautilus|thunar|Thunar|nemo|pcmanfm|pcmanfm-qt|io\\.elementary\\.files)" },
  tag = "+files",
})

-- Here Super + W closes a tab first.
hl.window_rule({
  name = "tom-tabs",
  match = { class = "(firefox|org\\.mozilla\\.firefox|org\\.gnome\\.(TextEditor|Papers|Evince)|evince|gedit|code|Code|code-oss|VSCodium|codium|dev\\.zed\\.Zed)" },
  tag = "+tabs",
})

-- The file dialogs and questions that apps get through the desktop portal.
hl.window_rule({
  name = "tom-portal",
  match = { class = "xdg-desktop-portal-gtk" },
  float = true,
  center = true,
  size = { 875, 600 },
})

-- A video taken out of the browser stays in the corner, on every workspace.
hl.window_rule({
  name = "tom-picture-in-picture",
  match = { title = "(Picture.?in.?[Pp]icture)" },
  float = true,
  pin = true,
  size = { 600, 338 },
  keep_aspect_ratio = true,
  move = { "(monitor_w-window_w-40)", "(monitor_h*0.04)" },
})

-- The shell's own guides are read next to other windows, not tiled among them.
-- Their titles are in the language of the shell.
hl.window_rule({
  name = "tom-guides",
  match = { class = "tom-settings", title = "(Welcome to Tom|Help|Chào mừng đến với Tom|Trợ giúp)" },
  float = true,
  center = true,
})
