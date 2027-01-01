#!/usr/bin/env python3
"""Build the tom-cursors theme from the drawings in src/.

Usage: build.py [--tools] [--source-id <text>] <source directory> <new directory>

Writes one theme directory that holds both formats: Hyprcursor (the drawings
themselves, sharp at any size) and XCursor (pixels, for GTK, Qt and X11 apps).
It needs only Python's standard library and gives the same bytes on every
machine: coordinates are rounded before use, the rest is plain IEEE arithmetic,
and nothing is compressed. With --tools the files are packed by xcursorgen and
hyprcursor-util instead, from the same drawings.

The drawings use a small part of SVG, listed in README.md. Anything else is an
error, because it would look different in the two formats.
"""

import argparse
import json
import math
import re
import struct
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
import zipfile
import zlib
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

SVG = "{http://www.w3.org/2000/svg}"
NAME = re.compile(r"[A-Za-z0-9_-]+")
CURVE_STEPS = 10
ROWS = 8  # sample rows per pixel; columns are exact
# A circle for round joins and caps, rounded so that every libm agrees.
CIRCLE = [(round(math.cos(math.tau * i / 24), 6), round(math.sin(math.tau * i / 24), 6)) for i in range(24)]


class Problem(Exception):
    pass


# --- drawings -----------------------------------------------------------------

class Shape:
    """One path: subpaths of points, how it is painted, and what it turns around."""

    def __init__(self, subpaths, fill, stroke, width, spin):
        self.subpaths, self.fill, self.stroke, self.width, self.spin = subpaths, fill, stroke, width, spin

    def turned(self, angle):
        if not self.spin or not angle:
            return self
        cx, cy = self.spin
        cos, sin = round(math.cos(angle), 9), round(math.sin(angle), 9)
        turn = lambda p: (round(cx + (p[0] - cx) * cos - (p[1] - cy) * sin, 3),
                          round(cy + (p[0] - cx) * sin + (p[1] - cy) * cos, 3))
        moved = [(closed, turn(start), [tuple(map(turn, part)) for part in parts])
                 for closed, start, parts in self.subpaths]
        return Shape(moved, self.fill, self.stroke, self.width, self.spin)


def parse_path(text):
    """[(closed, start, parts)], where a part is one point (a line) or three (a curve)."""
    tokens = re.findall(r"[A-Za-z]|-?(?:\d+\.?\d*|\.\d+)|[^\s,]", text)
    subpaths, at, command = [], 0, ""

    def numbers(count):
        nonlocal at
        values = tokens[at:at + count]
        at += count
        try:
            values = [float(value) for value in values]
        except ValueError:
            values = []
        if len(values) != count:
            raise Problem(f"path: {command} needs {count} numbers")
        return values

    while at < len(tokens):
        if tokens[at].isalpha():
            command = tokens[at]
            at += 1
        elif command == "M":
            command = "L"
        if command == "M":
            subpaths.append([False, tuple(numbers(2)), []])
        elif not subpaths or (subpaths[-1][0] and command != "Z"):
            raise Problem("path: must start with M")
        elif command == "Z":
            subpaths[-1][0] = True
        elif command == "L":
            subpaths[-1][2].append((tuple(numbers(2)),))
        elif command == "C":
            v = numbers(6)
            subpaths[-1][2].append(((v[0], v[1]), (v[2], v[3]), (v[4], v[5])))
        else:
            raise Problem(f"path: '{command}' is not supported, only M, L, C and Z")
    if not subpaths:
        raise Problem("path: is empty")
    return [tuple(subpath) for subpath in subpaths]


def color(element, name):
    value = element.get(name, "none")
    if value == "none":
        return None
    if not re.fullmatch(r"#[0-9a-f]{6}", value):
        raise Problem(f"{name} must be none or #rrggbb, not '{value}'")
    return value


def pair(text, what):
    try:
        x, y = map(float, text.split())
        return x, y
    except ValueError:
        raise Problem(f"{what} must be two numbers, not '{text}'") from None


def read_drawing(file):
    """The hotspot and paths of one source drawing."""
    try:
        root = ET.parse(file).getroot()
    except ET.ParseError as error:
        raise Problem(f"not valid XML: {error}") from None
    if root.tag != SVG + "svg" or root.get("viewBox") != "0 0 24 24":
        raise Problem("must be an SVG with viewBox=\"0 0 24 24\"")
    hotspot = pair(root.get("data-hotspot", ""), "data-hotspot")
    if not all(0 <= value < 24 for value in hotspot):
        raise Problem("data-hotspot is outside the drawing")
    paths = []

    def read(parent, spin):
        for element in parent:
            if element.tag == SVG + "g":
                unknown = set(element.keys()) - {"data-spin"}
                if not unknown:
                    read(element, pair(element.get("data-spin", ""), "data-spin"))
            elif element.tag == SVG + "path":
                unknown = set(element.keys()) - {"d", "fill", "stroke", "stroke-width", "stroke-linejoin", "stroke-linecap"}
                stroke = color(element, "stroke")
                # The other joins and caps are not implemented here.
                if stroke and (element.get("stroke-linejoin"), element.get("stroke-linecap", "round")) != ("round", "round"):
                    raise Problem("a stroke needs stroke-linejoin=\"round\" and stroke-linecap=\"round\"")
                subpaths = parse_path(element.get("d", ""))
                # Holes would need opposite directions; paint over instead.
                if color(element, "fill") and len(subpaths) != 1:
                    raise Problem("a filled path must have one outline")
                if stroke and not element.get("stroke-linecap") and not all(subpath[0] for subpath in subpaths):
                    raise Problem("an open stroke needs stroke-linecap=\"round\"")
                paths.append(Shape(subpaths, color(element, "fill"), stroke,
                                   float(element.get("stroke-width", 1)) if stroke else 0, spin))
            else:
                raise Problem(f"<{element.tag.replace(SVG, '')}> is not supported")
            if unknown:
                raise Problem(f"attribute not supported: {', '.join(sorted(unknown))}")

    read(root, None)
    if not paths:
        raise Problem("has no paths")
    return hotspot, paths


def layers(paths, shadow):
    """What is painted, in order: (color, opacity, offset, [(path, fill, stroke width)])."""
    result = []
    for step in shadow["steps"]:
        result.append(("#000000", step["opacity"], shadow["offset_y"],
                       [(path, path.fill is not None, path.width + 2 * step["grow"]) for path in paths]))
    for path in paths:
        if path.fill:
            result.append((path.fill, 1, 0, [(path, True, 0)]))
        if path.stroke:
            result.append((path.stroke, 1, 0, [(path, False, path.width)]))
    return result


def number(value):
    text = f"{value:.3f}".rstrip("0").rstrip(".")
    return "0" if text == "-0" else text


def write_svg(drawn):
    """The layers as an SVG for hyprcursor, which draws it with librsvg."""
    lines = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">']
    for paint, opacity, offset, shapes in drawn:
        indent = ""
        if opacity != 1:
            lines.append(f'<g opacity="{number(opacity)}" transform="translate(0 {number(offset)})">')
            indent = "  "
        for path, fill, width in shapes:
            words = []
            for closed, start, parts in path.subpaths:
                words.append("M" + " ".join(map(number, start)))
                for part in parts:
                    words.append(("L" if len(part) == 1 else "C") + " ".join(number(v) for point in part for v in point))
                if closed:
                    words.append("Z")
            stroke = f' stroke="{paint}" stroke-width="{number(width)}" stroke-linejoin="round" stroke-linecap="round"' if width else ""
            lines.append(f'{indent}<path d="{"".join(words)}" fill="{paint if fill else "none"}"{stroke}/>')
        if indent:
            lines.append("</g>")
    return "\n".join(lines + ["</svg>", ""])


# --- pixels -------------------------------------------------------------------

def flatten(path):
    """The subpaths as (closed, points)."""
    result = []
    for closed, start, parts in path.subpaths:
        points = [start]
        for part in parts:
            if len(part) == 1:
                points.append(part[0])
                continue
            (x0, y0), ((x1, y1), (x2, y2), (x3, y3)) = points[-1], part
            for step in range(1, CURVE_STEPS + 1):
                t = step / CURVE_STEPS
                u = 1 - t
                a, b, c, d = u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t
                points.append((a * x0 + b * x1 + c * x2 + d * x3, a * y0 + b * y1 + c * y2 + d * y3))
        points = [point for i, point in enumerate(points) if i == 0 or point != points[i - 1]]
        if closed and len(points) > 1 and points[0] == points[-1]:
            points.pop()
        result.append((closed, points))
    return result


def outline(closed, points, width):
    """A stroke as polygons that all turn the same way, so that they add up."""
    radius = width / 2
    ends = list(zip(points, points[1:] + points[:1] if closed else points[1:]))
    for (x0, y0), (x1, y1) in ends:
        length = math.sqrt((x1 - x0) ** 2 + (y1 - y0) ** 2)
        nx, ny = (y1 - y0) / length * radius, -(x1 - x0) / length * radius
        yield [(x0 + nx, y0 + ny), (x1 + nx, y1 + ny), (x1 - nx, y1 - ny), (x0 - nx, y0 - ny)]
    for x, y in points:
        yield [(x + radius * cx, y + radius * cy) for cx, cy in CIRCLE]


def cover(polygons, size):
    """How much of each pixel the union of the polygons covers, row by row."""
    rows = [[] for _ in range(size * ROWS)]
    for polygon in polygons:
        for (x0, y0), (x1, y1) in zip(polygon, polygon[1:] + polygon[:1]):
            if y0 == y1:
                continue
            way = 1
            if y0 > y1:
                x0, y0, x1, y1, way = x1, y1, x0, y0, -1
            first, last = max(math.ceil(y0 * ROWS - 0.5), 0), min(math.ceil(y1 * ROWS - 0.5), len(rows))
            slope = (x1 - x0) / (y1 - y0)
            for row in range(first, last):
                rows[row].append((x0 + ((row + 0.5) / ROWS - y0) * slope, way))
    result = []
    for top in range(0, len(rows), ROWS):
        line = None
        for crossings in rows[top:top + ROWS]:
            if not crossings:
                continue
            line = line or [0.0] * size
            crossings.sort()
            winding = 0
            for x, way in crossings:
                if winding == 0:
                    left = x
                winding += way
                if winding != 0:
                    continue
                start, end = max(left, 0.0), min(x, float(size))
                if end <= start:
                    continue
                first, last = int(start), int(end)
                if first == last:
                    line[first] += end - start
                    continue
                line[first] += first + 1 - start
                for column in range(first + 1, last):
                    line[column] += 1.0
                if last < size:
                    line[last] += end - last
        result.append(line)
    return result


def render(drawn, size):
    """The layers as premultiplied (blue, green, red, alpha) bytes."""
    scale = size / 24
    painted = {}
    for paint, opacity, offset, shapes in drawn:
        polygons = []
        for path, fill, width in shapes:
            for closed, points in flatten(path):
                points = [(x * scale, (y + offset) * scale) for x, y in points]
                if fill:
                    polygons.append(points if area(points) > 0 else points[::-1])
                if width:
                    polygons.extend(outline(closed, points, width * scale))
        channels = tuple(int(paint[i:i + 2], 16) / 255 for i in (1, 3, 5))
        for y, line in enumerate(cover(polygons, size)):
            if line is None:
                continue
            for x, covered in enumerate(line):
                if covered:
                    alpha = min(covered / ROWS, 1.0) * opacity
                    at = y * size + x
                    red, green, blue, old = painted.get(at, (0.0, 0.0, 0.0, 0.0))
                    keep = 1 - alpha
                    painted[at] = (channels[0] * alpha + red * keep, channels[1] * alpha + green * keep,
                                   channels[2] * alpha + blue * keep, alpha + old * keep)
    data = bytearray(size * size * 4)
    for at, (red, green, blue, alpha) in painted.items():
        data[at * 4:at * 4 + 4] = bytes(int(value * 255 + 0.5) for value in (blue, green, red, alpha))
    return bytes(data)


def area(points):
    return sum(x0 * y1 - x1 * y0 for (x0, y0), (x1, y1) in zip(points, points[1:] + points[:1]))


# --- files --------------------------------------------------------------------

def xcursor(images):
    """An XCursor file. images: [(size, hotspot x, hotspot y, delay, pixels)]."""
    head = 16 + 12 * len(images)
    contents, chunks = [], []
    for size, x, y, delay, pixels in images:
        contents.append(struct.pack("<3I", 0xFFFD0002, size, head + sum(map(len, chunks))))
        chunks.append(struct.pack("<9I", 36, 0xFFFD0002, size, 1, size, size, x, y, delay) + pixels)
    return b"".join([b"Xcur", struct.pack("<3I", 16, 0x10000, len(images)), *contents, *chunks])


def png(size, pixels):
    """A PNG for xcursorgen, which wants colors that are not premultiplied."""
    rows = bytearray()
    for at in range(0, len(pixels), 4):
        if at % (size * 4) == 0:
            rows.append(0)
        blue, green, red, alpha = pixels[at:at + 4]
        rows += bytes(min((value * 255 + alpha // 2) // alpha, 255) if alpha else 0 for value in (red, green, blue)) + bytes([alpha])
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"".join([b"\x89PNG\r\n\x1a\n", chunk(b"IHDR", struct.pack(">2I5B", size, size, 8, 6, 0, 0, 0)),
                     chunk(b"IDAT", zlib.compress(bytes(rows))), chunk(b"IEND", b"")])


def archive(files):
    """A .hlc file: an uncompressed zip with a fixed date."""
    with tempfile.TemporaryFile() as out:
        with zipfile.ZipFile(out, "w", zipfile.ZIP_STORED) as pack:
            for name, text in files:
                entry = zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0))
                entry.create_system, entry.external_attr = 3, 0o644 << 16
                pack.writestr(entry, text)
        out.seek(0)
        return out.read()


def hotspot_at(hotspot, size):
    """The hotspot in pixels, rounded like hyprcursor does it."""
    return tuple(min(math.floor(value / 24 * size + 0.5), size - 1) for value in hotspot)


def draw(job):
    """Everything one cursor needs: (name, [(file, svg text)], [xcursor images])."""
    name, file, theme, cursor = job
    try:
        hotspot, paths = read_drawing(file)
    except Problem as problem:
        raise Problem(f"{file}: {problem}") from None
    spins = any(path.spin for path in paths)
    if spins != ("frames" in cursor):
        raise Problem(f"{file}: data-spin and \"frames\" in theme.json belong together")
    frames, delay = cursor.get("frames", 1), cursor.get("delay", 0)
    vectors, images = [], []
    for frame in range(frames):
        drawn = layers([path.turned(math.tau * frame / frames) for path in paths], theme["shadow"])
        vectors.append((f"{name}{f'-{frame:02}' if spins else ''}.svg", write_svg(drawn)))
        for size in theme["sizes"]:
            images.append((size, *hotspot_at(hotspot, size), delay, render(drawn, size)))
    # XCursor files list the images by size, then by frame.
    images.sort(key=lambda image: image[0])
    # The numbers are fractions of the drawing.
    meta = ["resize_algorithm = none", f"hotspot_x = {hotspot[0] / 24:.6f}", f"hotspot_y = {hotspot[1] / 24:.6f}"]
    meta += [f"define_override = {alias}" for alias in cursor.get("aliases", [])]
    meta += [f"define_size = 0, {file}" + (f", {delay}" if spins else "") for file, _ in vectors]
    return name, [("meta.hl", "\n".join(meta) + "\n"), *vectors], images


def read_theme(source):
    file = source / "theme.json"
    try:
        theme = json.loads(file.read_text())
        cursors, sizes, shadow = theme["cursors"], theme["sizes"], theme["shadow"]
        shadow["offset_y"], [(step["grow"], step["opacity"]) for step in shadow["steps"]]
        names = [name for name, cursor in cursors.items() for name in [name, *cursor.get("aliases", [])]]
        if not sizes or not all(isinstance(size, int) and 8 <= size <= 256 for size in sizes):
            raise Problem(f"{file}: sizes must be whole numbers from 8 to 256")
        for cursor in cursors.values():
            if "frames" in cursor and not (2 <= cursor["frames"] <= 99 and cursor["delay"] > 0):
                raise Problem(f"{file}: an animation needs 2 to 99 frames and a delay")
        for field in ("id", "name", "description", "version"):
            if not re.fullmatch(r"[^\r\n#]+", theme[field]):
                raise Problem(f"{file}: {field} must be one line without #")
    except (OSError, json.JSONDecodeError, KeyError, TypeError, AttributeError) as error:
        raise Problem(f"{file}: {type(error).__name__}: {error}") from None
    for name in [theme["id"], *names]:
        if not NAME.fullmatch(name):
            raise Problem(f"{file}: '{name}' is not a cursor name")
    doubled = sorted({name for name in names if names.count(name) > 1})
    if doubled:
        raise Problem(f"{file}: used twice: {', '.join(doubled)}")
    drawings = {path.stem for path in source.glob("src/*.svg")}
    if drawings != set(cursors):
        raise Problem(f"{file}: does not match the drawings in src/: {', '.join(sorted(drawings ^ set(cursors)))}")
    return theme


def run(command, **options):
    done = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, **options)
    if done.returncode != 0:
        raise Problem(f"{command[0]} failed: {done.stdout.strip() or f'status {done.returncode}'}")


def pack_with_tools(theme, drawn, manifest, out):
    with tempfile.TemporaryDirectory() as work:
        work = Path(work)
        shapes = work / "theme/hyprcursors"
        shapes.mkdir(parents=True)
        (work / "theme/manifest.hl").write_text(manifest)
        for name, files, images in drawn:
            (shapes / name).mkdir()
            for file, text in files:
                (shapes / name / file).write_text(text)
            lines = []
            for i, (size, x, y, delay, pixels) in enumerate(images):
                (work / f"{name}-{i}.png").write_bytes(png(size, pixels))
                lines.append(f"{size} {x} {y} {name}-{i}.png" + (f" {delay}" if delay else ""))
            (work / f"{name}.conf").write_text("\n".join(lines) + "\n")
            run(["xcursorgen", "-p", str(work), str(work / f"{name}.conf"), str(out / "cursors" / name)])
        run(["hyprcursor-util", "--create", str(work / "theme"), "--output", str(work)], input="y\n")
        made = work / f"theme_{theme['id']}"
        for name, _, _ in drawn:
            file = made / "hyprcursors" / f"{name}.hlc"
            if not file.is_file():
                raise Problem(f"hyprcursor-util did not write {file.name}")
            (out / "hyprcursors" / file.name).write_bytes(file.read_bytes())


def build(source, out, tools, source_id):
    theme = read_theme(source)
    with ProcessPoolExecutor() as pool:
        drawn = list(pool.map(draw, [(name, source / "src" / f"{name}.svg", theme, cursor)
                                     for name, cursor in theme["cursors"].items()]))
    # hyprcursor finds a theme by this name or by its directory, and other
    # programs only by the directory. So both are the id.
    manifest = "".join(f"{key} = {value}\n" for key, value in [
        ("name", theme["id"]), ("description", theme["description"]), ("version", theme["version"]),
        ("cursors_directory", "hyprcursors")])
    for name in ("cursors", "hyprcursors"):
        (out / name).mkdir(parents=True)
    if tools:
        pack_with_tools(theme, drawn, manifest, out)
    else:
        for name, files, images in drawn:
            (out / "cursors" / name).write_bytes(xcursor(images))
            (out / "hyprcursors" / f"{name}.hlc").write_bytes(archive(files))
    for name, cursor in theme["cursors"].items():
        for alias in cursor.get("aliases", []):
            (out / "cursors" / alias).symlink_to(name)
    (out / "manifest.hl").write_text(manifest)
    (out / "index.theme").write_text(f"[Icon Theme]\nName={theme['name']}\nComment={theme['description']}\n")
    record = {"id": theme["id"], "version": theme["version"], "sizes": theme["sizes"], "cursors": len(theme["cursors"]),
              "packed_by": "xcursorgen and hyprcursor-util" if tools else "tom", "source": source_id}
    (out / "tom-cursors.json").write_text(json.dumps(record, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--tools", action="store_true")
    parser.add_argument("--source-id", default="")
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    options = parser.parse_args()
    try:
        build(options.source, options.output, options.tools, options.source_id)
    except (Problem, OSError) as problem:
        sys.exit(f"tom: cursor build: {problem}")


if __name__ == "__main__":
    main()
