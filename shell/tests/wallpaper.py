"""The default Tom wallpaper on desktop and lock, against stubs; see harness.py.

Usage: wallpaper.py <repository> <temporary directory> [<screenshot directory>]
"""

from pathlib import Path

import harness
from harness import REPO, check, finish, js, name, names, panels, quickshell, search, tom, wait

WALLPAPERS = {
    mode: REPO / f"branding/wallpapers/tom-default-{mode}.png"
    for mode in ("light", "dark")
}


def wallpapers():
    return [window for window in panels() if name(window) == "tom-wallpaper"]


def source(window, item):
    return search(window, f"item.objectName === '{item}'", "String(item.source)") or ""


def default_source(value, mode):
    return value.endswith(f"/branding/wallpapers/tom-default-{mode}.png")


check(all(path.is_file() and path.stat().st_size > 0 for path in WALLPAPERS.values()),
      "light and dark default wallpaper files exist")
check(wait(lambda: len(wallpapers()) == 1), "the desktop has one wallpaper background layer")
background = wallpapers()[0]
check(harness.layer(background).layer == 0, "the wallpaper is on the background layer")
check(wait(lambda: default_source(source(background, "tom-wallpaper-image"), js("theme.mode"))),
      "the desktop background shows the wallpaper for the active theme mode")

tom("theme", "set", "tom-light")
check(wait(lambda: js("theme.mode") == "light" and js("theme.id") == "tom-light"),
      "the light theme applies")
check(wait(lambda: len(wallpapers()) == 1
           and default_source(source(wallpapers()[0], "tom-wallpaper-image"), "light")),
      "the light theme shows the light wallpaper")

tom("theme", "set", "tom-dark")
check(wait(lambda: js("theme.mode") == "dark" and js("theme.id") == "tom-dark"),
      "the dark theme applies")
check(wait(lambda: len(wallpapers()) == 1
           and default_source(source(wallpapers()[0], "tom-wallpaper-image"), "dark")),
      "the dark theme shows the dark wallpaper")

tom("style", "set", "sleek")
check(wait(lambda: js("style.id") == "sleek" and "tom-dock" in names()), "the sleek style applies")
check(wait(lambda: len(wallpapers()) == 1
           and default_source(source(wallpapers()[0], "tom-wallpaper-image"), "dark")),
      "the sleek style keeps the wallpaper for the active mode")

quickshell.plug({"name": "left", "width": 1920, "height": 1080},
                {"name": "right", "width": 1080, "height": 1920})
check(wait(lambda: len(wallpapers()) == 2), "every screen gets a wallpaper background layer")
check(all(harness.layer(window).layer == 0 for window in wallpapers()),
      "each screen's wallpaper stays on the background layer")
check(all(default_source(source(window, "tom-wallpaper-image"), "dark") for window in wallpapers()),
      "each screen shows the wallpaper for the active mode")
quickshell.plug({"name": "one"})
check(wait(lambda: len(wallpapers()) == 1), "removing screens removes their wallpaper layers")

js("lock.lock()")
check(wait(lambda: js("lock.state.phase") == "locked" and "lock" in names()), "the lock covers the screen")
lock_window = next(window for window in panels() if name(window) == "lock")
check(wait(lambda: default_source(source(lock_window, "lock-wallpaper"), js("theme.mode"))),
      "the lock screen shows the wallpaper for the active mode")

finish()
