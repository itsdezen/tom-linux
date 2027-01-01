#!/usr/bin/env python3
"""Draw the pictures and colors of the Tom boot splash from the Tom logo and theme.

  packages/tom-splash/render-assets.py           write the pictures and colors
  packages/tom-splash/render-assets.py --check   fail if they are out of date

The colors come from themes/tom-dark/theme.json and are written into
tom/tom.script, both .plymouth files, tom/colors for the QML splash and the
fallback defaults in default/splash/ui/SplashColors.qml, so a theme change
cannot leave the splash behind. Only the standard library is used. The
pictures are twice as large as on a 900 pixel high screen, so that the splash
scales them down, not up.
"""

import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "lib/tom"))
import brand_export  # noqa: E402

MARK = ROOT / "branding/logo/concept-paw-beans.svg"
LOCKUP = ROOT / "branding/exports/concept-paw-beans/concept-paw-beans-wordmark.svg"
THEME = ROOT / "themes/tom-dark/theme.json"
SPLASH_COLORS_QML = ROOT / "default/splash/ui/SplashColors.qml"
CLEAR = (0, 0, 0, 0.0)
COLORS_BEGIN = "# BEGIN generated theme colors"
COLORS_END = "# END generated theme colors"
QML_COLORS_BEGIN = "// BEGIN generated theme colors"
QML_COLORS_END = "// END generated theme colors"


def rgb(text):
    return tuple(int(text[index:index + 2], 16) for index in (1, 3, 5))


def theme_colors():
    return json.loads(THEME.read_text(encoding="utf-8"))["colors"]


def palette(colors):
    return {
        "background": colors["background"],
        "foreground": colors["foreground"],
        "muted": colors.get("muted", colors["foreground"]),
        "accent": colors["accent"],
        "error": colors.get("error", colors.get("red", colors["accent"])),
    }


def color_file(found):
    return "".join(f"{key}={found[key].lower()}\n"
                   for key in ("background", "foreground", "muted", "accent", "error"))


def qml_colors_block(found):
    return "\n".join((
        QML_COLORS_BEGIN,
        "    const result = {",
        f'      background: "{found["background"].lower()}",',
        f'      foreground: "{found["foreground"].lower()}",',
        f'      muted: "{found["muted"].lower()}",',
        f'      accent: "{found["accent"].lower()}",',
        f'      error: "{found["error"].lower()}"',
        "    }",
        "    " + QML_COLORS_END,
    ))


def qml_text(current, found):
    if current.count(QML_COLORS_BEGIN) != 1 or current.count(QML_COLORS_END) != 1:
        sys.exit("SplashColors.qml needs one generated theme colors block")
    before, rest = current.split(QML_COLORS_BEGIN, 1)
    _, after = rest.split(QML_COLORS_END, 1)
    return before + qml_colors_block(found) + after


def channels(color):
    return [f"{channel / 255:.6f}" for channel in rgb(color)]


def colors_block(colors):
    background = ", ".join(channels(colors["background"]))
    globals_text = []
    for name, token in (("text", "foreground"), ("muted", "muted"), ("accent", "accent")):
        red, green, blue = channels(colors[token])
        globals_text.append(
            f"global.{name}_red = {red}; global.{name}_green = {green}; global.{name}_blue = {blue};")
    return "\n".join((
        COLORS_BEGIN,
        "# Colors of the tom-dark theme; generated from themes/tom-dark/theme.json.",
        "# Change the theme, then run packages/tom-splash/render-assets.py.",
        f"Window.SetBackgroundTopColor({background});",
        f"Window.SetBackgroundBottomColor({background});",
        *globals_text,
        COLORS_END,
    ))


def script_text(current, colors):
    if current.count(COLORS_BEGIN) != 1 or current.count(COLORS_END) != 1:
        sys.exit("tom.script needs one generated theme colors block")
    before, rest = current.split(COLORS_BEGIN, 1)
    _, after = rest.split(COLORS_END, 1)
    return before + colors_block(colors) + after


def plymouth_text(current, colors):
    updated, count = re.subn(
        r"(?m)^ConsoleLogBackgroundColor=0[xX][0-9A-Fa-f]{6}$",
        "ConsoleLogBackgroundColor=0x" + colors["background"].lstrip("#").lower(), current)
    if count != 1:
        sys.exit("a .plymouth file needs one ConsoleLogBackgroundColor line")
    return updated


def png(pixels, width, height):
    """A PNG of (red, green, blue, coverage) pixels."""
    raw = bytearray()
    for row in range(height):
        raw.append(0)
        for red, green, blue, alpha in pixels[row * width:(row + 1) * width]:
            raw += bytes((red, green, blue, round(alpha * 255))) if alpha > 0 else b"\0\0\0\0"
    chunk = brand_export.png_chunk
    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", brand_export.struct.pack(">2I5B", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", brand_export.zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b""))


def tinted(coverage, color):
    return [(*color, min(alpha, 1.0)) if alpha else CLEAR for alpha in coverage]


def strokes(width, height):
    """The coverage of the word beside the mark: lines and a circle with round ends."""
    text = LOCKUP.read_text(encoding="utf-8")
    group = re.search(r'<g fill="none"[^>]*stroke-width="(\d+)"[^>]*>(.*?)</g>', text, re.S)
    radius = int(group[1]) / 2
    coverage = [0.0] * (width * height)

    def put(x0, y0, x1, y1, distance):
        for y in range(max(int(y0), 0), min(int(y1) + 1, height)):
            for x in range(max(int(x0), 0), min(int(x1) + 1, width)):
                value = min(max(radius + 0.5 - distance(x + 0.5, y + 0.5), 0.0), 1.0)
                coverage[y * width + x] = max(coverage[y * width + x], value)

    for cx, cy, r in re.findall(r'<circle cx="(\d+)" cy="(\d+)" r="(\d+)"', group[2]):
        cx, cy, r = int(cx), int(cy), int(r)
        reach = r + radius + 1
        put(cx - reach, cy - reach, cx + reach, cy + reach,
            lambda x, y: abs(((x - cx) ** 2 + (y - cy) ** 2) ** 0.5 - r))
    for data in re.findall(r'<path d="([^"]+)"', group[2]):
        for points in lines(data):
            for a, b in zip(points, points[1:]):
                put(min(a[0], b[0]) - radius - 1, min(a[1], b[1]) - radius - 1,
                    max(a[0], b[0]) + radius + 1, max(a[1], b[1]) + radius + 1,
                    lambda x, y: brand_export.dist_to_segment((x, y), a, b))
    return coverage


def lines(data):
    """The points of open paths made of M, H, V and C, which is all the word needs."""
    found, points = [], []
    for command, numbers in re.findall(r"([MHVC])([^MHVC]*)", data):
        values = [float(value) for value in numbers.split()]
        if command == "M":
            points = [tuple(values)]
            found.append(points)
        elif command == "H":
            points.append((values[0], points[-1][1]))
        elif command == "V":
            points.append((points[-1][0], values[0]))
        else:
            for index in range(0, len(values), 6):
                p0 = points[-1]
                p1, p2, p3 = (tuple(values[index + step:index + step + 2]) for step in (0, 2, 4))
                for step in range(1, 25):
                    t = step / 24
                    points.append(tuple((1 - t) ** 3 * p0[axis] + 3 * (1 - t) ** 2 * t * p1[axis]
                                        + 3 * (1 - t) * t * t * p2[axis] + t ** 3 * p3[axis] for axis in (0, 1)))
    return found


def logo(color):
    """The mark and the word side by side, as in the exported lockup, without its margin."""
    width, height = brand_export.WORDMARK_VIEW
    coverage = strokes(width, height)
    size, left, top = 205, 16, 28
    viewbox, shapes = brand_export.read_svg(MARK)
    for index, alpha in enumerate(brand_export.render_coverage(shapes, viewbox, size, size)):
        if alpha:
            place = (top + index // size) * width + left + index % size
            coverage[place] = max(coverage[place], alpha)
    filled = [divmod(index, width) for index, alpha in enumerate(coverage) if alpha > 0]
    y0, y1 = min(y for y, _ in filled), max(y for y, _ in filled) + 1
    x0, x1 = min(x for _, x in filled), max(x for _, x in filled) + 1
    cropped = [coverage[y * width + x] for y in range(y0, y1) for x in range(x0, x1)]
    return tinted(cropped, color), x1 - x0, y1 - y0


def box(width, height, radius, border, line, fill):
    """A rounded rectangle with a border."""
    pixels = []
    for y in range(height):
        for x in range(width):
            dx = max(radius - (x + 0.5), x + 0.5 - (width - radius), 0.0)
            dy = max(radius - (y + 0.5), y + 0.5 - (height - radius), 0.0)
            inside = radius - (dx * dx + dy * dy) ** 0.5 if dx or dy else min(
                x + 0.5, y + 0.5, width - x - 0.5, height - y - 0.5)
            if dx == 0 or dy == 0:
                inside = min(x + 0.5, y + 0.5, width - x - 0.5, height - y - 0.5)
            outer = min(max(inside + 0.5, 0.0), 1.0)
            inner = min(max(inside - border + 0.5, 0.0), 1.0)
            pixels.append((*(round(a + (b - a) * inner) for a, b in zip(line, fill)), outer))
    return png(pixels, width, height)


def lock(width, height, color):
    """A closed padlock."""
    body, middle, radius, thick = round(height * 0.44), width / 2, width * 0.32, width * 0.11
    coverage = []
    for y in range(height):
        for x in range(width):
            px, py = x + 0.5, y + 0.5
            if y >= body:
                dx = max(6 - px, px - (width - 6), 0.0)
                dy = max(body + 6 - py, py - (height - 6), 0.0)
                alpha = 6.5 - (dx * dx + dy * dy) ** 0.5 if dx and dy else 1.0
            else:
                top = radius + thick / 2 + 1
                distance = ((px - middle) ** 2 + min(py - top, 0.0) ** 2) ** 0.5
                alpha = thick / 2 + 0.5 - abs(distance - radius)
            coverage.append(min(max(alpha, 0.0), 1.0))
    return png(tinted(coverage, color), width, height)


def pictures(colors):
    found = palette(colors)
    foreground, border, surface = (rgb(colors[name]) for name in ("foreground", "border", "surface"))
    lockup, width, height = logo(foreground)
    accent_lockup, accent_width, accent_height = logo(rgb(found["accent"]))
    return {
        "logo.png": png(lockup, width, height),
        "logo-accent.png": png(accent_lockup, accent_width, accent_height),
        "entry.png": box(572, 96, 12, 3, border, surface),
        "lock.png": lock(66, 76, foreground),
        "bullet.png": box(14, 14, 7, 0, foreground, foreground),
        "progress-box.png": box(600, 20, 4, 0, border, border),
        "progress-bar.png": box(600, 20, 4, 0, foreground, foreground),
    }


def files():
    colors = theme_colors()
    found = palette(colors)
    rendered = {}
    for name, data in pictures(colors).items():
        rendered["tom/" + name] = (HERE / "tom" / name, data)
    rendered["tom/colors"] = (HERE / "tom/colors", color_file(found).encode("utf-8"))
    for name in ("tom/tom.script", "tom/tom.plymouth", "tom-vi/tom-vi.plymouth"):
        current = (HERE / name).read_text(encoding="utf-8")
        updated = script_text(current, colors) if name.endswith(".script") else plymouth_text(current, colors)
        rendered[name] = (HERE / name, updated.encode("utf-8"))
    current = SPLASH_COLORS_QML.read_text(encoding="utf-8")
    rendered["default/splash/ui/SplashColors.qml"] = (
        SPLASH_COLORS_QML, qml_text(current, found).encode("utf-8"))
    return rendered


def main():
    check = sys.argv[1:] == ["--check"]
    if sys.argv[1:] and not check:
        sys.exit(__doc__)
    stale = []
    for name, (path, data) in files().items():
        if check:
            if not path.is_file() or path.read_bytes() != data:
                stale.append(name)
        else:
            path.write_bytes(data)
    if stale:
        sys.exit("out of date, run packages/tom-splash/render-assets.py: " + ", ".join(stale))
    print("ok - boot splash pictures and colors " + ("match the logo and the theme" if check else "written"))


if __name__ == "__main__":
    main()
