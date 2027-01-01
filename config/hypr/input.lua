-- Keyboard, mouse and touchpad defaults. They match the defaults in
-- shell/settings/registry.json, which Settings shows.

-- The layout chosen at installation, if the system has one. layouts.lua makes
-- sure that shortcuts work with it.
local function system_layout()
  local found = {}
  local file = io.open(os.getenv("TOM_VCONSOLE_CONF") or "/etc/vconsole.conf", "r")
  if not file then return found end
  for line in file:lines() do
    local key, value = line:match("^%s*(XKB%u+)%s*=%s*[\"']?([%w,_%-:]*)")
    if key then found[key] = value end
  end
  file:close()
  return found
end

local system = system_layout()

hl.config({
  input = {
    kb_layout = system.XKBLAYOUT or "us",
    kb_variant = system.XKBVARIANT or "",
    kb_options = system.XKBOPTIONS or "",
    repeat_rate = 25,
    repeat_delay = 600,
    -- A click gives a window the keyboard, the pointer alone never does. It can
    -- still scroll a window behind; 0 would leave that out.
    follow_mouse = 2,
    float_switch_override_focus = 0,
    sensitivity = 0,
    left_handed = false,
    -- Mouse and touchpad have independent natural-scroll settings.
    -- The touchpad keeps its own value below, so changing the mouse never
    -- changes how the touchpad scrolls.
    natural_scroll = true,
    touchpad = {
      natural_scroll = true,
      tap_to_click = true,
      tap_and_drag = true,
      -- Let the finger leave the touchpad briefly while dragging and return.
      drag_lock = 1,
      disable_while_typing = true,
      clickfinger_behavior = true,
    },
  },
  misc = {
    key_press_enables_dpms = true,
    mouse_move_enables_dpms = true,
    mouse_move_focuses_monitor = false,
  },
  -- The pointer stays where it is when the keyboard changes the window.
  cursor = { no_warps = true },
})

hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })
