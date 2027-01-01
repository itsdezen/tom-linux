#!/usr/bin/env python3
"""Deterministic offline branding exports for the Tom logo concepts.

Every `branding/logo/concept-*.svg` is exported into a deterministic tree:

  <out>/<concept>/<concept>-wordmark.svg
  <out>/<concept>/<concept>-16.png ... <concept>-1024.png
  <out>/<concept>/<concept>-ascii.txt
  <out>/contact-sheet.svg
  <out>/index.md
  <out>/manifest.json  (dimensions + SHA-256 for every exported file)

The final Tom logo is `concept-paw-beans`; all five concepts stay exported
side by side, with the selected concept marked and the other four retained as
archived explorations. The built-in pure-Python rasterizer is the default renderer
so exports are offline and byte-deterministic without host fonts, librsvg or
ImageMagick. `--renderer rsvg-convert|inkscape` is available only when that
tool is installed and fails clearly otherwise. Nothing in this module touches
the network.
"""

import argparse
import hashlib
import json
import math
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path

FORMAT = 1
SIZES = (16, 32, 64, 128, 256, 512, 1024)
ASCII_COLS = 40
ASCII_ROWS = 20
ASCII_RAMP = " .:-=+*#%@"
WORDMARK_VIEW = (640, 256)
CONTACT_COLUMNS = 3
CONTACT_CARD = (352, 700)
CONTACT_GAP = 24
CONTACT_LEFT = 48
CONTACT_TOP = 100
CONTACT_BOTTOM = 40
DEFAULT_COLOR = "#111111"
CURVE_TOLERANCE = 0.08
VERTICAL_SAMPLES = 4
TOKEN_RE = re.compile(r"[A-Za-z]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?")
HEX_RE = re.compile(r"^#[0-9a-fA-F]{6}$")

CONCEPT_INFO = {
    "concept-head": (
        "Geometric cat head with integrated pointed ears",
        "Archived exploration (not selected): most minimal mark; works down to 16 px",
    ),
    "concept-head-eyes": (
        "Cat head with negative-space eyes and nose",
        "Archived exploration (not selected): more character while staying solid and flat",
    ),
    "concept-sitting": (
        "Sitting cat with curling tail",
        "Archived exploration (not selected): storyful; works as an app icon / boot logo",
    ),
    "concept-paw": (
        "Refined solid cat paw silhouette with smooth equal-rim curved cutouts",
        "Archived exploration (not selected): smooth equal-rim curves, plump egg-shaped beans, rounded shield pad and original unique plump silhouette; works at 16 px",
    ),
    "concept-paw-beans": (
        "Refined minimal five-bean cat paw print with smooth curved beans",
        "Selected final Tom logo: evenly spaced smooth curved plump beans, rounded pad and original unique plump silhouette; works at 16 px",
    ),
}

SELECTED_CONCEPT = "concept-paw-beans"


class BrandError(Exception):
    pass


# --- SVG reading --------------------------------------------------------------


def local_name(tag):
    return tag.rsplit("}", 1)[-1]


def parse_viewbox(root):
    raw = root.get("viewBox")
    if not raw:
        raise BrandError("SVG is missing viewBox")
    parts = raw.replace(",", " ").split()
    if len(parts) != 4:
        raise BrandError(f"invalid SVG viewBox: {raw!r}")
    try:
        x, y, width, height = (float(part) for part in parts)
    except ValueError:
        raise BrandError(f"invalid SVG viewBox: {raw!r}") from None
    if width <= 0 or height <= 0:
        raise BrandError(f"SVG viewBox must have positive size: {raw!r}")
    return x, y, width, height


def parse_color(value):
    if not HEX_RE.fullmatch(value):
        raise BrandError(f"only solid #rrggbb fills are supported, got {value!r}")
    return tuple(int(value[i:i + 2], 16) for i in (1, 3, 5))


def dist_to_segment(point, a, b):
    px, py = point
    ax, ay = a
    bx, by = b
    dx, dy = bx - ax, by - ay
    length2 = dx * dx + dy * dy
    if length2 == 0:
        return math.hypot(px - ax, py - ay)
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / length2))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def flatten_cubic(p0, p1, p2, p3, out, depth=0):
    if depth >= 10 or max(dist_to_segment(p1, p0, p3), dist_to_segment(p2, p0, p3)) <= CURVE_TOLERANCE:
        out.append(p3)
        return
    p01 = ((p0[0] + p1[0]) / 2, (p0[1] + p1[1]) / 2)
    p12 = ((p1[0] + p2[0]) / 2, (p1[1] + p2[1]) / 2)
    p23 = ((p2[0] + p3[0]) / 2, (p2[1] + p3[1]) / 2)
    p012 = ((p01[0] + p12[0]) / 2, (p01[1] + p12[1]) / 2)
    p123 = ((p12[0] + p23[0]) / 2, (p12[1] + p23[1]) / 2)
    mid = ((p012[0] + p123[0]) / 2, (p012[1] + p123[1]) / 2)
    flatten_cubic(p0, p01, p012, mid, out, depth + 1)
    flatten_cubic(mid, p123, p23, p3, out, depth + 1)


def flatten_quad(p0, p1, p2, out, depth=0):
    if depth >= 10 or dist_to_segment(p1, p0, p2) <= CURVE_TOLERANCE:
        out.append(p2)
        return
    p01 = ((p0[0] + p1[0]) / 2, (p0[1] + p1[1]) / 2)
    p12 = ((p1[0] + p2[0]) / 2, (p1[1] + p2[1]) / 2)
    mid = ((p01[0] + p12[0]) / 2, (p01[1] + p12[1]) / 2)
    flatten_quad(p0, p01, mid, out, depth + 1)
    flatten_quad(mid, p12, p2, out, depth + 1)


def parse_path(text):
    """Parse SVG path data into a list of flattened subpath point lists."""
    tokens = TOKEN_RE.findall(text or "")
    if not tokens:
        raise BrandError("empty SVG path data")
    index = 0
    command = None
    cur = (0.0, 0.0)
    start = (0.0, 0.0)
    subpaths = []
    points = []
    last_command = None
    last_control = None

    def number():
        nonlocal index
        if index >= len(tokens):
            raise BrandError(f"SVG path command {command} is missing numbers")
        token = tokens[index]
        index += 1
        try:
            return float(token)
        except ValueError:
            raise BrandError(f"SVG path command {command} has non-numeric argument {token!r}") from None

    def numbers(count):
        return [number() for _ in range(count)]

    def flush(close=False):
        nonlocal points
        if len(points) > 1:
            subpaths.append(points)
        elif close and points:
            pass
        points = []

    def ensure_points():
        nonlocal points
        if not points:
            points = [start]

    while index < len(tokens):
        token = tokens[index]
        if token.isalpha():
            if token not in "MmLlHhVvCcSsQqTtZz":
                raise BrandError(f"SVG path command {token!r} is not supported")
            command = token
            index += 1
            if command in "Zz":
                flush(close=True)
                cur = start
                last_command = "Z"
                last_control = None
                continue
        else:
            if command is None:
                raise BrandError("SVG path must start with a command")
            if command in "Mm":
                command = "L" if command == "M" else "l"

        relative = command.islower()
        upper = command.upper()
        ox, oy = cur if relative else (0.0, 0.0)

        if upper == "M":
            x, y = numbers(2)
            flush()
            cur = (ox + x, oy + y)
            start = cur
            points = [cur]
            last_command = upper
            last_control = None
            command = "l" if relative else "L"
        elif upper == "L":
            x, y = numbers(2)
            ensure_points()
            cur = (ox + x, oy + y)
            points.append(cur)
            last_command = upper
            last_control = None
        elif upper == "H":
            (x,) = numbers(1)
            ensure_points()
            cur = (ox + x, cur[1])
            points.append(cur)
            last_command = upper
            last_control = None
        elif upper == "V":
            (y,) = numbers(1)
            ensure_points()
            cur = (cur[0], oy + y)
            points.append(cur)
            last_command = upper
            last_control = None
        elif upper == "C":
            x1, y1, x2, y2, x, y = numbers(6)
            ensure_points()
            p0 = cur
            p1 = (ox + x1, oy + y1)
            p2 = (ox + x2, oy + y2)
            p3 = (ox + x, oy + y)
            flatten_cubic(p0, p1, p2, p3, points)
            cur = p3
            last_control = p2
            last_command = upper
        elif upper == "S":
            x2, y2, x, y = numbers(4)
            ensure_points()
            p0 = cur
            if last_command in ("C", "S") and last_control is not None:
                p1 = (2 * p0[0] - last_control[0], 2 * p0[1] - last_control[1])
            else:
                p1 = p0
            p2 = (ox + x2, oy + y2)
            p3 = (ox + x, oy + y)
            flatten_cubic(p0, p1, p2, p3, points)
            cur = p3
            last_control = p2
            last_command = upper
        elif upper == "Q":
            x1, y1, x, y = numbers(4)
            ensure_points()
            p0 = cur
            p1 = (ox + x1, oy + y1)
            p2 = (ox + x, oy + y)
            flatten_quad(p0, p1, p2, points)
            cur = p2
            last_control = p1
            last_command = upper
        elif upper == "T":
            x, y = numbers(2)
            ensure_points()
            p0 = cur
            if last_command in ("Q", "T") and last_control is not None:
                p1 = (2 * p0[0] - last_control[0], 2 * p0[1] - last_control[1])
            else:
                p1 = p0
            p2 = (ox + x, oy + y)
            flatten_quad(p0, p1, p2, points)
            cur = p2
            last_control = p1
            last_command = upper
        else:
            raise BrandError(f"SVG path command {command!r} is not supported")

    flush()
    if not subpaths:
        raise BrandError("SVG path has no drawable subpaths")
    return subpaths


def read_svg(path):
    """Return (viewBox, shapes) for a solid-fill SVG concept."""
    try:
        root = ET.parse(path).getroot()
    except ET.ParseError as exc:
        raise BrandError(f"{path.name}: invalid SVG XML: {exc}") from None
    if local_name(root.tag) != "svg":
        raise BrandError(f"{path.name}: root element is not <svg>")
    viewbox = parse_viewbox(root)
    shapes = []

    def walk(element, inherited_fill, inherited_rule):
        tag = local_name(element.tag)
        if tag in ("svg", "g"):
            allowed = (
                {"fill", "fill-rule"}
                if tag == "g"
                else {"viewBox", "width", "height", "role", "aria-label"}
            )
            extra = set(element.attrib) - allowed
            if extra:
                raise BrandError(
                    f"{path.name}: unsupported <{tag}> attribute(s): {', '.join(sorted(extra))}"
                )
            fill = element.get("fill", inherited_fill)
            rule = element.get("fill-rule", inherited_rule)
            for child in element:
                walk(child, fill, rule)
        elif tag == "path":
            extra = set(element.attrib) - {"d", "fill", "fill-rule"}
            if extra:
                raise BrandError(
                    f"{path.name}: unsupported <path> attribute(s): {', '.join(sorted(extra))}"
                )
            fill = element.get("fill", inherited_fill or DEFAULT_COLOR)
            parse_color(fill)
            rule = element.get("fill-rule", inherited_rule or "nonzero")
            if rule not in ("nonzero", "evenodd"):
                raise BrandError(f"{path.name}: unsupported fill-rule {rule!r}")
            subpaths = parse_path(element.get("d", ""))
            shapes.append((subpaths, rule, fill))
        else:
            raise BrandError(f"{path.name}: unsupported SVG element <{tag}>")

    walk(root, None, "nonzero")
    if not shapes:
        raise BrandError(f"{path.name}: SVG contains no paths")
    return viewbox, shapes


def inner_svg_markup(path):
    text = path.read_text(encoding="utf-8")
    match = re.search(r"<svg\b[^>]*>(.*)</svg>\s*$", text, flags=re.S | re.I)
    if not match:
        raise BrandError(f"{path.name}: cannot extract SVG markup")
    return match.group(1).strip()


# --- pure-Python rasterizer ---------------------------------------------------


def collect_edges(shapes, viewbox):
    vb_x, vb_y, vb_w, vb_h = viewbox
    collected = []
    for subpaths, rule, _fill in shapes:
        edges = []
        for points in subpaths:
            for (x0, y0), (x1, y1) in zip(points, points[1:] + points[:1]):
                if y0 == y1:
                    continue
                if y0 > y1:
                    x0, y0, x1, y1 = x1, y1, x0, y0
                    direction = -1
                else:
                    direction = 1
                edges.append((x0, y0, x1, y1, direction))
        collected.append((edges, rule))
    return collected, (vb_x, vb_y, vb_w, vb_h)


def render_coverage(shapes, viewbox, width, height, vertical_samples=VERTICAL_SAMPLES):
    """Coverage (0..1 floats) of the union of opaque shapes on width x height."""
    collected, (vb_x, vb_y, vb_w, vb_h) = collect_edges(shapes, viewbox)
    final = [0.0] * (width * height)

    for edges, rule in collected:
        shape = [0.0] * (width * height)
        x_scale = width / vb_w
        y_scale = height / vb_h
        for py in range(height):
            row = [0.0] * width
            for sample in range(vertical_samples):
                vy = vb_y + (py + (sample + 0.5) / vertical_samples) / y_scale
                hits = []
                for x0, y0, x1, y1, direction in edges:
                    if y0 <= vy < y1:
                        x = x0 + (vy - y0) * (x1 - x0) / (y1 - y0)
                        hits.append((x, direction))
                if not hits:
                    continue
                hits.sort()
                spans = []
                if rule == "evenodd":
                    for i in range(0, len(hits) - 1, 2):
                        spans.append((hits[i][0], hits[i + 1][0]))
                else:
                    winding = 0
                    left = 0.0
                    for x, direction in hits:
                        previous = winding
                        winding += direction
                        if previous == 0 and winding != 0:
                            left = x
                        elif previous != 0 and winding == 0:
                            spans.append((left, x))
                for xa, xb in spans:
                    u0 = (xa - vb_x) * x_scale
                    u1 = (xb - vb_x) * x_scale
                    if u1 <= 0 or u0 >= width or u1 <= u0:
                        continue
                    u0 = max(u0, 0.0)
                    u1 = min(u1, float(width))
                    first = int(math.floor(u0))
                    last = int(math.ceil(u1))
                    if first == last:
                        row[first] += u1 - u0
                        continue
                    row[first] += first + 1 - u0
                    for px in range(first + 1, last):
                        row[px] += 1.0
                    if last > first and last <= width:
                        row[last - 1] -= (last - u1)
            base = py * width
            share = 1.0 / vertical_samples
            for px, value in enumerate(row):
                if value:
                    shape[base + px] += value * share

        for i, alpha in enumerate(shape):
            if alpha:
                if alpha > 1.0:
                    alpha = 1.0
                old = final[i]
                final[i] = alpha + old * (1.0 - alpha)
    return final


def png_chunk(kind, data):
    return (
        struct.pack(">I", len(data))
        + kind
        + data
        + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    )


def png_bytes(coverage, width, height, color=(17, 17, 17)):
    red, green, blue = color
    lookup = [bytes((0, 0, 0, 0))] + [
        bytes((red, green, blue, alpha)) for alpha in range(1, 256)
    ]
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        base = y * width
        for x in range(width):
            alpha = coverage[base + x]
            value = int(alpha * 255.0 + 0.5)
            if value < 0:
                value = 0
            elif value > 255:
                value = 255
            raw += lookup[value]
    return b"".join(
        [
            b"\x89PNG\r\n\x1a\n",
            png_chunk(b"IHDR", struct.pack(">2I5B", width, height, 8, 6, 0, 0, 0)),
            png_chunk(b"IDAT", zlib.compress(bytes(raw), 9)),
            png_chunk(b"IEND", b""),
        ]
    )


def render_builtin(concept, size):
    viewbox, shapes = read_svg(concept["svg"])
    coverage = render_coverage(shapes, viewbox, size, size)
    color = parse_color(DEFAULT_COLOR)
    return png_bytes(coverage, size, size, color)


def render_external(tool_name, concept, size):
    executable = shutil.which(tool_name)
    if not executable:
        raise BrandError(
            f"renderer not found on PATH: {tool_name} "
            "(install it or use --renderer builtin)"
        )
    svg = concept["svg"]
    if tool_name == "rsvg-convert":
        proc = subprocess.run(
            [executable, "--width", str(size), "--height", str(size), "--format", "png", str(svg)],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        if proc.returncode != 0:
            detail = proc.stderr.decode("utf-8", "replace").strip()
            raise BrandError(f"rsvg-convert failed for {svg.name} at {size}px: {detail}")
        return proc.stdout
    if tool_name == "inkscape":
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "out.png"
            proc = subprocess.run(
                [
                    executable,
                    str(svg),
                    "--export-type=png",
                    f"--export-filename={out}",
                    f"--export-width={size}",
                    f"--export-height={size}",
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            if proc.returncode != 0 or not out.is_file():
                detail = proc.stderr.decode("utf-8", "replace").strip()
                raise BrandError(f"inkscape failed for {svg.name} at {size}px: {detail}")
            return out.read_bytes()
    raise BrandError(f"unsupported external renderer: {tool_name}")


# --- text/SVG exports ---------------------------------------------------------


def wordmark_svg(concept):
    markup = inner_svg_markup(concept["svg"])
    name = concept["name"]
    if name == SELECTED_CONCEPT:
        aria = "Tom final logo lockup with lowercase tom wordmark"
        title = f"Tom final logo lockup — selected final logo: {name}"
    else:
        aria = "Tom archived logo concept lockup with lowercase tom wordmark"
        title = f"Tom archived logo concept lockup — {name} — archived, not selected"
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 256" role="img" '
        f'aria-label="{xml_escape(aria)}">\n'
        f'  <title>{xml_escape(title)}</title>\n'
        f'  <g transform="translate(16 28) scale(0.8)">\n    {markup}\n  </g>\n'
        '  <g fill="none" stroke="#111111" stroke-width="24" stroke-linecap="round" '
        'stroke-linejoin="round">\n'
        '    <path d="M272 54V148C272 170 286 182 310 182"/>\n'
        '    <path d="M236 94H306"/>\n'
        '    <circle cx="378" cy="138" r="46"/>\n'
        '    <path d="M466 92V186"/>\n'
        '    <path d="M466 126C466 104 496 94 514 104C526 111 530 124 530 138V186"/>\n'
        '    <path d="M530 126C530 104 560 94 578 104C590 111 594 124 594 138V186"/>\n'
        '  </g>\n'
        '</svg>\n'
    )


def ascii_art(concept):
    viewbox, shapes = read_svg(concept["svg"])
    width = ASCII_COLS * 4
    height = ASCII_ROWS * 4
    coverage = render_coverage(shapes, viewbox, width, height, vertical_samples=4)
    lines = []
    for row in range(ASCII_ROWS):
        chars = []
        for col in range(ASCII_COLS):
            total = 0.0
            for sy in range(4):
                base = (row * 4 + sy) * width + col * 4
                total += sum(coverage[base:base + 4])
            value = total / 16.0
            index = int(value * (len(ASCII_RAMP) - 1) + 0.5)
            if index < 0:
                index = 0
            elif index >= len(ASCII_RAMP):
                index = len(ASCII_RAMP) - 1
            chars.append(ASCII_RAMP[index])
        line = "".join(chars).rstrip()
        lines.append(line)
    return "\n".join(lines) + "\n"


def xml_escape(text):
    return (
        text.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
    )


def wrap_text(text, width):
    words = text.split()
    lines = []
    current = ""
    for word in words:
        candidate = word if not current else f"{current} {word}"
        if len(candidate) <= width:
            current = candidate
        else:
            if current:
                lines.append(current)
            current = word
    if current:
        lines.append(current)
    return lines


def contact_sheet_dimensions(count):
    """Wrapped card grid dimensions for `count` concepts (3 columns max)."""
    columns = min(CONTACT_COLUMNS, max(1, count))
    rows = max(1, math.ceil(count / CONTACT_COLUMNS))
    card_w, card_h = CONTACT_CARD
    width = CONTACT_LEFT * 2 + columns * card_w + max(0, columns - 1) * CONTACT_GAP
    height = CONTACT_TOP + rows * card_h + max(0, rows - 1) * CONTACT_GAP + CONTACT_BOTTOM
    return width, height


def contact_sheet_svg(concepts, ascii_by_concept):
    card_w, card_h = CONTACT_CARD
    width, height = contact_sheet_dimensions(len(concepts))
    lines = [
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" '
        f'width="{width}" height="{height}" role="img" '
        'aria-label="Tom logo concepts contact sheet — final logo selected">',
        f"  <title>Tom logo concepts — final logo selected: {SELECTED_CONCEPT}; other concepts archived</title>",
        f'  <rect width="{width}" height="{height}" fill="#f4f4f2"/>',
        '  <text x="48" y="52" font-family="sans-serif" font-size="28" font-weight="600" '
        f'fill="#111111">Tom — final logo: {xml_escape(SELECTED_CONCEPT)} (selected)</text>',
        '  <text x="48" y="78" font-family="sans-serif" font-size="14" fill="#444444">'
        f"Selected final logo: {xml_escape(SELECTED_CONCEPT)}. The other four concepts "
        "are archived explorations for reference only.</text>",
    ]
    for index, concept in enumerate(concepts):
        name = concept["name"]
        row = index // CONTACT_COLUMNS
        column = index % CONTACT_COLUMNS
        row_count = min(CONTACT_COLUMNS, len(concepts) - row * CONTACT_COLUMNS)
        row_width = row_count * card_w + max(0, row_count - 1) * CONTACT_GAP
        row_left = (width - row_width) // 2
        x = row_left + column * (card_w + CONTACT_GAP)
        top = CONTACT_TOP + row * (card_h + CONTACT_GAP)
        selected = name == SELECTED_CONCEPT
        title, note = CONCEPT_INFO.get(name, (name, "Original SVG concept"))
        if selected:
            card_style = 'fill="#ffffff" stroke="#111111" stroke-width="4"'
            badge_fill = "#111111"
            badge_stroke = ""
            badge_text_fill = "#ffffff"
            badge_label = "FINAL"
        else:
            card_style = 'fill="#ffffff" stroke="#d8d8d4"'
            badge_fill = "#ecece8"
            badge_stroke = ' stroke="#d8d8d4"'
            badge_text_fill = "#666666"
            badge_label = "ARCHIVED"
        lines.extend(
            [
                f'  <rect x="{x}" y="{top}" width="{card_w}" height="{card_h}" rx="18" '
                f'{card_style}/>',
                f'  <rect x="{x + card_w - 100}" y="{top + 2}" width="72" height="18" rx="9" '
                f'fill="{badge_fill}"{badge_stroke}/>',
                f'  <text x="{x + card_w - 64}" y="{top + 15}" text-anchor="middle" '
                f'font-family="sans-serif" font-size="9" font-weight="700" '
                f'fill="{badge_text_fill}">{badge_label}</text>',
                f'  <image x="{x + 76}" y="{top + 24}" width="200" height="200" '
                f'href="{xml_escape(name + "/" + name + "-256.png")}"/>',
                f'  <text x="{x + 24}" y="{top + 258}" font-family="monospace" '
                f'font-size="16" font-weight="600" fill="#111111">{xml_escape(name)}</text>',
            ]
        )
        note_y = top + 282
        for line in wrap_text(title, 42):
            lines.append(
                f'  <text x="{x + 24}" y="{note_y}" font-family="sans-serif" '
                f'font-size="12" fill="#333333">{xml_escape(line)}</text>'
            )
            note_y += 16
        for line in wrap_text(note, 48):
            lines.append(
                f'  <text x="{x + 24}" y="{note_y}" font-family="sans-serif" '
                f'font-size="11" fill="#666666">{xml_escape(line)}</text>'
            )
            note_y += 15
        lines.extend(
            [
                f'  <image x="{x + 24}" y="{top + 336}" width="304" height="118" '
                f'href="{xml_escape(name + "/" + name + "-wordmark.svg")}"/>',
                f'  <text x="{x + 24}" y="{top + 474}" font-family="sans-serif" '
                f'font-size="10" fill="#777777">ASCII preview ({ASCII_COLS}x{ASCII_ROWS})</text>',
                f'  <text x="{x + 24}" y="{top + 490}" font-family="monospace" '
                f'font-size="7" fill="#333333" xml:space="preserve">',
            ]
        )
        for art_line in ascii_by_concept[name].rstrip("\n").splitlines():
            lines.append(f'    <tspan x="{x + 24}" dy="7.4">{xml_escape(art_line)}</tspan>')
        # The first tspan also advances dy; reset the text baseline cleanly.
        lines.append("  </text>")
        if selected:
            status_label = "Selected final logo"
            status_fill = "#111111"
            status_weight = ' font-weight="600"'
        else:
            status_label = "Archived exploration (not selected)"
            status_fill = "#777777"
            status_weight = ""
        lines.append(
            f'  <text x="{x + 24}" y="{top + 654}" font-family="sans-serif" '
            f'font-size="10"{status_weight} fill="{status_fill}">{status_label}</text>'
        )
        lines.append(
            f'  <text x="{x + 24}" y="{top + 670}" font-family="monospace" '
            f'font-size="10" fill="#555555">PNG 16–1024 · wordmark SVG · ASCII</text>'
        )
    lines.append("</svg>\n")
    return "\n".join(lines)


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def build_exports(source_dir, renderer_name):
    source_dir = Path(source_dir)
    if not source_dir.is_dir():
        raise BrandError(f"concept directory not found: {source_dir}")
    svg_paths = sorted(source_dir.glob("*.svg"))
    if not svg_paths:
        raise BrandError(f"no concept-*.svg files found in {source_dir}")
    preferred = list(CONCEPT_INFO)
    svg_paths.sort(
        key=lambda path: (
            0 if path.stem in preferred else 1,
            preferred.index(path.stem) if path.stem in preferred else 0,
            path.stem,
        )
    )
    concepts = []
    for svg in svg_paths:
        if not svg.stem.startswith("concept-"):
            # Only documented concept-* logos are exported; keep the source
            # directory free for non-concept working files.
            continue
        # Validate the SVG early so failures name the source file.
        try:
            read_svg(svg)
        except BrandError as exc:
            detail = str(exc)
            if not detail.startswith(f"{svg.name}:"):
                detail = f"{svg.name}: {detail}"
            raise BrandError(detail) from None
        concepts.append({"name": svg.stem, "svg": svg, "source": svg.name})
    if not concepts:
        raise BrandError(f"no concept-*.svg files found in {source_dir}")

    files = {}
    entries = []
    manifest_concepts = []
    ascii_by_concept = {}

    for concept in concepts:
        name = concept["name"]
        concept["source_sha256"] = sha256_bytes(concept["svg"].read_bytes())
        wordmark = wordmark_svg(concept).encode("utf-8")
        rel = f"{name}/{name}-wordmark.svg"
        files[rel] = wordmark
        entries.append(
            {
                "path": rel,
                "concept": name,
                "kind": "wordmark-svg",
                "renderer": "builtin-svg",
                "width": WORDMARK_VIEW[0],
                "height": WORDMARK_VIEW[1],
                "bytes": len(wordmark),
                "sha256": sha256_bytes(wordmark),
            }
        )
        for size in SIZES:
            if renderer_name == "builtin":
                data = render_builtin(concept, size)
            else:
                data = render_external(renderer_name, concept, size)
            rel = f"{name}/{name}-{size}.png"
            files[rel] = data
            entries.append(
                {
                    "path": rel,
                    "concept": name,
                    "kind": "mark-png",
                    "renderer": "builtin-python" if renderer_name == "builtin" else renderer_name,
                    "width": size,
                    "height": size,
                    "bytes": len(data),
                    "sha256": sha256_bytes(data),
                }
            )
        ascii_text = ascii_art(concept)
        ascii_by_concept[name] = ascii_text
        data = ascii_text.encode("utf-8")
        rel = f"{name}/{name}-ascii.txt"
        files[rel] = data
        entries.append(
            {
                "path": rel,
                "concept": name,
                "kind": "ascii-art",
                "renderer": "builtin-ascii",
                "width": ASCII_COLS,
                "height": ASCII_ROWS,
                "bytes": len(data),
                "sha256": sha256_bytes(data),
            }
        )
        manifest_concepts.append(
            {
                "name": name,
                "source": concept["source"],
                "source_sha256": concept["source_sha256"],
                "title": CONCEPT_INFO.get(name, (name, ""))[0],
                "selected": name == SELECTED_CONCEPT,
                "wordmark": f"{name}/{name}-wordmark.svg",
                "ascii": f"{name}/{name}-ascii.txt",
                "png": {str(size): f"{name}/{name}-{size}.png" for size in SIZES},
            }
        )

    contact_width, contact_height = contact_sheet_dimensions(len(concepts))
    contact = contact_sheet_svg(concepts, ascii_by_concept).encode("utf-8")
    files["contact-sheet.svg"] = contact
    entries.append(
        {
            "path": "contact-sheet.svg",
            "concept": None,
            "kind": "contact-sheet",
            "renderer": "builtin-svg",
            "width": contact_width,
            "height": contact_height,
            "bytes": len(contact),
            "sha256": sha256_bytes(contact),
        }
    )

    entries.sort(key=lambda item: item["path"])
    index_lines = [
        "# Tom logo exports",
        "",
        "Generated by `bin/tom-brand-export` from [`../logo/`](../logo/). "
        "Verify that committed exports match their sources with "
        "`bin/tom-brand-export --check`.",
        "",
        f"**Selected final logo: `{SELECTED_CONCEPT}`.** The final Tom logo is "
        f"`{SELECTED_CONCEPT}`; the other four concepts remain archived explorations "
        "for reference only. All five concept sources and exports stay in this tree "
        "with the selected concept marked.",
        "",
        "- Contact sheet: [`contact-sheet.svg`](contact-sheet.svg) "
        f"({contact_width}x{contact_height}, wrapped {CONTACT_COLUMNS}-column card grid; "
        f"selected final logo `{SELECTED_CONCEPT}` highlighted)",
        "- Machine-readable manifest: [`manifest.json`](manifest.json) "
        f"(format {FORMAT}; checksums and dimensions for {len(entries) + 1} files; "
        f"this manifest completes the {len(entries) + 2}-file export tree)",
        "- PNG sizes: " + ", ".join(f"{size}" for size in SIZES),
        "- Built-in renderer: pure-Python deterministic rasterizer (offline; "
        "optional `rsvg-convert`/`inkscape` only when installed)",
        "",
        "## Concept artifacts",
        "",
        "| File | Kind | Dimensions | Status | SHA-256 |",
        "|---|---|---|---|---|",
    ]
    for entry in entries:
        dims = (
            f"{entry['width']}x{entry['height']}"
            if entry["width"] is not None and entry["height"] is not None
            else "-"
        )
        if entry["concept"] == SELECTED_CONCEPT:
            status = "**selected final logo**"
        elif entry["concept"] is not None:
            status = "archived"
        else:
            status = "-"
        index_lines.append(
            f"| [`{entry['path']}`]({entry['path']}) | {entry['kind']} | "
            f"{dims} | {status} | `{entry['sha256']}` |"
        )
    index_lines.extend(
        [
            "",
            "## Concepts",
            "",
            "| Concept | Status | Source | Title | Notes |",
            "|---|---|---|---|---|",
        ]
    )
    for item in manifest_concepts:
        notes = CONCEPT_INFO.get(item["name"], ("", ""))[1]
        status = "**selected final logo**" if item["selected"] else "archived exploration"
        index_lines.append(
            f"| `{item['name']}` | {status} | "
            f"[`{item['source']}`](../logo/{item['source']}) | "
            f"{item['title']} | {notes} |"
        )
    index_lines.extend(
        [
            "",
            "The casing of a generated file is fixed; regenerate everything atomically "
            "with `bin/tom-brand-export --out branding/exports`.",
            "",
        ]
    )
    index_bytes = "\n".join(index_lines).encode("utf-8")
    files["index.md"] = index_bytes
    entries.append(
        {
            "path": "index.md",
            "concept": None,
            "kind": "index",
            "renderer": "builtin-text",
            "width": None,
            "height": None,
            "bytes": len(index_bytes),
            "sha256": sha256_bytes(index_bytes),
        }
    )
    entries.sort(key=lambda item: item["path"])

    manifest = {
        "format": FORMAT,
        "kind": "tom-branding-exports",
        "generator": "bin/tom-brand-export",
        "renderer": "builtin-python" if renderer_name == "builtin" else renderer_name,
        "final_logo_selected": True,
        "selected_concept": SELECTED_CONCEPT,
        "product_decision": f"selected:{SELECTED_CONCEPT}",
        "sizes": list(SIZES),
        "ascii": {"columns": ASCII_COLS, "rows": ASCII_ROWS},
        "wordmark": {"width": WORDMARK_VIEW[0], "height": WORDMARK_VIEW[1]},
        "contact_sheet": {"width": contact_width, "height": contact_height},
        "concepts": manifest_concepts,
        "files": entries,
    }
    manifest_bytes = (json.dumps(manifest, indent=2, sort_keys=False) + "\n").encode("utf-8")
    files["manifest.json"] = manifest_bytes
    return files, manifest


# --- writing argument parsing -------------------------------------------------


def write_exports(out_dir, files, manifest):
    out_dir = Path(out_dir)
    if out_dir.exists() and not out_dir.is_dir():
        raise BrandError(f"output path is not a directory: {out_dir}")
    if out_dir.is_dir() and any(out_dir.iterdir()):
        manifest_path = out_dir / "manifest.json"
        managed = False
        if manifest_path.is_file():
            try:
                data = json.loads(manifest_path.read_text(encoding="utf-8"))
                managed = (
                    isinstance(data, dict)
                    and data.get("kind") == "tom-branding-exports"
                    and data.get("format") == FORMAT
                )
            except (OSError, ValueError):
                managed = False
        if not managed:
            raise BrandError(
                f"refusing to overwrite non-export directory: {out_dir} "
                "(pass an empty path or a previous tom-brand-export output)"
            )
    out_dir.mkdir(parents=True, exist_ok=True)
    for rel, data in sorted(files.items()):
        if rel == "manifest.json":
            continue
        path = out_dir / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    manifest_path = out_dir / "manifest.json"
    manifest_path.write_bytes(files["manifest.json"])
    expected = set(files)
    for path in sorted(out_dir.rglob("*"), reverse=True):
        rel = path.relative_to(out_dir).as_posix()
        if path.is_file() or path.is_symlink():
            if rel not in expected:
                path.unlink()
        elif path.is_dir():
            try:
                if not any(path.iterdir()):
                    path.rmdir()
            except OSError:
                pass
    return len(files)


def check_exports(out_dir, files):
    out_dir = Path(out_dir)
    if not out_dir.is_dir():
        raise BrandError(f"export directory not found: {out_dir}")
    actual = {
        path.relative_to(out_dir).as_posix(): path
        for path in out_dir.rglob("*")
        if path.is_file() or path.is_symlink()
    }
    problems = []
    for rel, expected in sorted(files.items()):
        path = actual.get(rel)
        if path is None:
            problems.append(f"missing: {rel}")
            continue
        if path.is_symlink():
            problems.append(f"unexpected symlink: {rel}")
            continue
        if path.read_bytes() != expected:
            problems.append(f"changed: {rel}")
    for rel in sorted(set(actual) - set(files)):
        problems.append(f"unexpected: {rel}")
    if problems:
        raise BrandError(
            "branding exports are out of date (run bin/tom-brand-export to regenerate):\n  "
            + "\n  ".join(problems)
        )
    return len(files)


def list_concepts(source_dir):
    source_dir = Path(source_dir)
    if not source_dir.is_dir():
        raise BrandError(f"concept directory not found: {source_dir}")
    concepts = []
    preferred = list(CONCEPT_INFO)
    svgs = sorted(
        source_dir.glob("concept-*.svg"),
        key=lambda path: (
            0 if path.stem in preferred else 1,
            preferred.index(path.stem) if path.stem in preferred else 0,
            path.stem,
        ),
    )
    for svg in svgs:
        read_svg(svg)
        title, note = CONCEPT_INFO.get(svg.stem, (svg.stem, ""))
        concepts.append((svg.stem, svg.name, title, note))
    if not concepts:
        raise BrandError(f"no concept-*.svg files found in {source_dir}")
    return concepts


def repo_root():
    return Path(__file__).resolve().parents[2]


def parse_args(argv):
    parser = argparse.ArgumentParser(
        prog="tom-brand-export",
        description=(
            "Export deterministic offline branding assets (wordmark SVG, PNG sizes, "
            "ASCII art, contact sheet, index and manifest) for every Tom logo concept. "
            f"Final logo selected: {SELECTED_CONCEPT}; other concepts archived."
        ),
    )
    parser.add_argument(
        "--out",
        default=None,
        help="output directory (default: <repo>/branding/exports)",
    )
    parser.add_argument(
        "--source",
        default=None,
        help="concept SVG directory (default: <repo>/branding/logo)",
    )
    parser.add_argument(
        "--renderer",
        choices=("builtin", "rsvg-convert", "inkscape"),
        default="builtin",
        help=(
            "PNG renderer: builtin pure-Python deterministic rasterizer (default) or an "
            "optional host rsvg-convert/inkscape (missing tools fail clearly)"
        ),
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="verify existing exports match sources byte-for-byte without writing",
    )
    parser.add_argument(
        "--list",
        action="store_true",
        help="list available concepts without exporting",
    )
    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(sys.argv[1:] if argv is None else argv)
    root = repo_root()
    source = Path(args.source) if args.source else root / "branding" / "logo"
    out = Path(args.out) if args.out else root / "branding" / "exports"
    try:
        if args.list:
            for name, source_name, title, note in list_concepts(source):
                suffix = f" — {title}" if title and title != name else ""
                marker = " (selected)" if name == SELECTED_CONCEPT else ""
                print(f"{name}\t{source_name}{suffix}{marker}")
            return 0
        files, manifest = build_exports(source, args.renderer)
        if args.check:
            count = check_exports(out, files)
            print(
                f"ok - branding exports match sources ({count} files, "
                f"renderer {manifest['renderer']}, final logo selected: "
                f"{manifest['selected_concept']})"
            )
            return 0
        count = write_exports(out, files, manifest)
        print(
            f"wrote {count} branding files for {len(manifest['concepts'])} concepts to "
            f"{out} (renderer {manifest['renderer']}; final logo selected: "
            f"{manifest['selected_concept']})"
        )
        return 0
    except BrandError as exc:
        print(f"tom-brand-export: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
