#!/usr/bin/env python3
"""The full-screen installer: every choice is a list for the arrow keys and Enter.

`Screen` shows a vertically centered welcome screen, one question at a time
under Tom's mark, a gum table summary and a progress/status screen. Lists,
fields, tables and confirmations use gum when it is present; the same screens
are drawn here when it is missing, in monochrome, or when a widget needs
something gum has none of. `Wizard` asks the questions of lib/tom/installer.py,
which owns their options, checks and errors.

Presentation patterns (centered logo and padding, welcome action, theme-driven
gum styling, table summary, progress/tips and resize redraws) include
MIT-licensed contributions Copyright (c) 2026 Anton Hvornum; see
THIRD-PARTY-NOTICES.md. Tom's wording, branding, logo art, choices, flow and
implementation are its own.
"""

import copy
import inspect
import json
import os
import re
import choices
import select
import shutil
import subprocess
import sys
import termios
import time
import tty
import unicodedata
from collections import namedtuple
from pathlib import Path

BACK = object()
ESCAPE_WAIT = 0.1
RESIZE_POLL = 0.5
LIST_LINES = 10
# Tom's selected mark alone (`concept-paw-beans`), rendered in terminal cells
# from branding/logo/concept-paw-beans.svg. No wordmark strokes.
LOGO = """\
     :#@@@#:  :#@@@#:
     +@@@@@%  %@@@@@+
=%%%+.-+#*+.  .+*#+-.+%%%=
#@@@@@   .=*%%*=.   @@@@@#
 .-=-..=%@@@@@@@@%=..-=-.
     =@@@@@@@@@@@@@@=
     -#@@@%%++%%@@@#-""".splitlines()
LOGO_MARK_WIDTH = max(map(len, LOGO))
# The layout column stays wide enough for the old lockup and easy centering.
LOGO_WIDTH = max(LOGO_MARK_WIDTH, 59)
# The widest content column; narrow terminals use the remaining width, wide
# terminals keep a stable centered column under the logo padding.
CONTENT_WIDTH = 88
# On a smaller screen the longest page needs the lines of the logo lockup.
LOGO_FROM = 34
CSI_KEYS = {
    "A": "up", "B": "down", "C": "right", "D": "left", "H": "home", "F": "end", "Z": "up",
    "1~": "home", "7~": "home", "4~": "end", "8~": "end", "5~": "pageup", "6~": "pagedown",
}
CONTROL_KEYS = {
    "\r": "enter", "\n": "enter", "\t": "down", "\x7f": "backspace", "\b": "backspace", "\x15": "clear", "\x0c": "redraw",
}
ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]")
# Tom installer's neutral black/white palette. The desktop theme is not used
# for installer chrome unless TOM_INSTALLER_THEME explicitly overrides it.
FALLBACK_COLORS = {
    "background": "#000000",
    "surface": "#111111",
    "surface_raised": "#1a1a1a",
    "border": "#2a2a2a",
    "foreground": "#ffffff",
    "muted": "#9a9a9a",
    "accent": "#ffffff",
    "accent_foreground": "#000000",
    "selection": "#262626",
    "selection_foreground": "#ffffff",
    "cursor": "#ffffff",
    "red": "#e5776f",
    "green": "#74b392",
    "yellow": "#dcb865",
    "blue": "#ffffff",
    "cyan": "#ffffff",
    "bright_white": "#ffffff",
}
COLOR_RE = re.compile(r"^#[0-9a-fA-F]{6}$")
# Tip keys shown on the progress/status screens, in order.
TIP_KEYS = (
    "installer.tui.tip.search",
    "installer.tui.tip.updates",
    "installer.tui.tip.apps",
    "installer.tui.tip.shortcuts",
    "installer.tui.tip.welcome",
    "installer.tui.tip.keep_open",
)
# The order of the install steps for the localized status labels.
STEP_KEYS = (
    "prepare-disk", "enroll-tpm2", "install-root", "copy-root",
    "boot-images", "install-bootloader", "write-manifest", "close-disk",
)


def repo_root():
    return Path(__file__).resolve().parents[2]


def theme_path():
    override = os.environ.get("TOM_INSTALLER_THEME")
    return Path(override) if override else None


def load_theme_colors(path=None):
    """Installer palette: neutral black/white, with an optional theme override."""
    colors = dict(FALLBACK_COLORS)
    path = Path(path) if path else theme_path()
    if path is None:
        return colors
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        loaded = data.get("colors") if isinstance(data, dict) else None
        if isinstance(loaded, dict):
            for key, value in loaded.items():
                if key in colors and isinstance(value, str) and COLOR_RE.match(value):
                    colors[key] = value.lower()
    except (OSError, ValueError, TypeError):
        pass
    return colors


def rgb(color):
    return tuple(int(color[index:index + 2], 16) for index in (1, 3, 5))


def xterm256(color):
    """The closest xterm-256 index, for terminals without truecolor."""
    red, green, blue = rgb(color)
    levels = (0, 95, 135, 175, 215, 255)

    def nearest(value):
        return min(range(len(levels)), key=lambda index: abs(levels[index] - value))

    ri, gi, bi = nearest(red), nearest(green), nearest(blue)
    cube = (levels[ri], levels[gi], levels[bi])
    cube_distance = sum((a - b) ** 2 for a, b in zip(cube, (red, green, blue)))
    gray_index, gray_distance = min(
        ((index, sum((8 + 10 * index - value) ** 2 for value in (red, green, blue))) for index in range(24)),
        key=lambda item: item[1])
    if gray_distance < cube_distance:
        return 232 + gray_index
    return 16 + 36 * ri + 6 * gi + bi


def fg(color, truecolor=True):
    if truecolor:
        red, green, blue = rgb(color)
        return f"38;2;{red};{green};{blue}"
    return f"38;5;{xterm256(color)}"


def bg(color, truecolor=True):
    if truecolor:
        red, green, blue = rgb(color)
        return f"48;2;{red};{green};{blue}"
    return f"48;5;{xterm256(color)}"


def styles_for_theme(colors):
    # kmscon and modern terminals draw 24-bit codes exactly; the fallback is a
    # 256-colour approximation for older terminals.
    truecolor = os.environ.get("COLORTERM", "").lower() in ("truecolor", "24bit") or os.environ.get("TERM") == "kmscon"
    return {
        "logo": "1;" + fg(colors["accent"], truecolor),
        "header": "1;" + fg(colors["foreground"], truecolor),
        "cursor": "1;" + fg(colors["accent"], truecolor),
        "accent": fg(colors["accent"], truecolor),
        "dim": fg(colors["muted"], truecolor),
        "error": "1;" + fg(colors["red"], truecolor),
        "question": "1;" + fg(colors["foreground"], truecolor),
        "button": "1;" + fg(colors["accent_foreground"], truecolor) + ";" + bg(colors["accent"], truecolor),
        "other": fg(colors["foreground"], truecolor) + ";" + bg(colors["surface"], truecolor),
        "good": "1;" + fg(colors["green"], truecolor),
        "": "",
    }


MONO_STYLES = {
    "logo": "1", "header": "1", "cursor": "7", "accent": "1", "dim": "", "error": "1",
    "question": "1", "button": "7", "other": "", "good": "1", "": "",
}
# Defaults for callers that inspect the palette before a Screen exists.
STYLES = styles_for_theme(load_theme_colors())


def gum_environment(colors):
    """gum's styling environment from Tom's theme tokens (not old ANSI colors)."""
    selection_bg = colors.get("selection", colors["surface"])
    selection_fg = colors.get("selection_foreground", colors["foreground"])
    bright = colors.get("bright_white", colors["foreground"])
    env = {
        "COLORTERM": "truecolor",
        "GUM_CHOOSE_SHOW_HELP": "false",
        "GUM_CONFIRM_SHOW_HELP": "false",
        "GUM_FILTER_SHOW_HELP": "false",
        "GUM_INPUT_SHOW_HELP": "false",
        "FOREGROUND": colors["foreground"],
        "BACKGROUND": colors["background"],
        "BORDER_FOREGROUND": colors["accent"],
        "BORDER_BACKGROUND": colors["background"],
        "GUM_CONFIRM_PROMPT_FOREGROUND": colors["accent"],
        "GUM_CONFIRM_PROMPT_BACKGROUND": colors["background"],
        "GUM_CONFIRM_SELECTED_FOREGROUND": colors["accent_foreground"],
        "GUM_CONFIRM_SELECTED_BACKGROUND": colors["accent"],
        "GUM_CONFIRM_UNSELECTED_FOREGROUND": colors["foreground"],
        "GUM_CONFIRM_UNSELECTED_BACKGROUND": colors["surface"],
        "GUM_INPUT_PROMPT_FOREGROUND": colors["accent"],
        "GUM_INPUT_PROMPT_BACKGROUND": colors["background"],
        "GUM_INPUT_PLACEHOLDER_FOREGROUND": colors["muted"],
        "GUM_INPUT_PLACEHOLDER_BACKGROUND": colors["background"],
        "GUM_INPUT_CURSOR_FOREGROUND": bright,
        "GUM_INPUT_CURSOR_BACKGROUND": colors["background"],
        "GUM_INPUT_HEADER_FOREGROUND": colors["foreground"],
        "GUM_INPUT_HEADER_BACKGROUND": colors["background"],
        "GUM_CHOOSE_CURSOR_FOREGROUND": colors["accent"],
        "GUM_CHOOSE_CURSOR_BACKGROUND": colors["background"],
        "GUM_CHOOSE_HEADER_FOREGROUND": colors["foreground"],
        "GUM_CHOOSE_HEADER_BACKGROUND": colors["background"],
        "GUM_CHOOSE_ITEM_FOREGROUND": colors["foreground"],
        "GUM_CHOOSE_ITEM_BACKGROUND": colors["background"],
        "GUM_CHOOSE_SELECTED_FOREGROUND": selection_fg,
        "GUM_CHOOSE_SELECTED_BACKGROUND": selection_bg,
        "GUM_FILTER_PROMPT_FOREGROUND": colors["accent"],
        "GUM_FILTER_PROMPT_BACKGROUND": colors["background"],
        "GUM_FILTER_TEXT_FOREGROUND": colors["foreground"],
        "GUM_FILTER_TEXT_BACKGROUND": colors["background"],
        "GUM_FILTER_MATCH_FOREGROUND": colors["accent"],
        "GUM_FILTER_MATCH_BACKGROUND": colors["background"],
        "GUM_FILTER_CURSOR_TEXT_FOREGROUND": bright,
        "GUM_FILTER_CURSOR_TEXT_BACKGROUND": colors["background"],
        "GUM_FILTER_SELECTED_FOREGROUND": selection_fg,
        "GUM_FILTER_SELECTED_BACKGROUND": selection_bg,
        "GUM_FILTER_INDICATOR_FOREGROUND": colors["accent"],
        "GUM_FILTER_INDICATOR_BACKGROUND": colors["background"],
        "GUM_FILTER_HEADER_FOREGROUND": colors["foreground"],
        "GUM_FILTER_HEADER_BACKGROUND": colors["background"],
        "GUM_FILTER_PLACEHOLDER_FOREGROUND": colors["muted"],
        "GUM_FILTER_PLACEHOLDER_BACKGROUND": colors["background"],
        "GUM_TABLE_HEADER_FOREGROUND": colors["foreground"],
        "GUM_TABLE_HEADER_BACKGROUND": colors["background"],
        "GUM_TABLE_CELL_FOREGROUND": colors["foreground"],
        "GUM_TABLE_CELL_BACKGROUND": colors["background"],
        "GUM_TABLE_BORDER_FOREGROUND": colors["muted"],
        "GUM_TABLE_BORDER_BACKGROUND": colors["background"],
        "GUM_TABLE_SELECTED_FOREGROUND": selection_fg,
        "GUM_TABLE_SELECTED_BACKGROUND": selection_bg,
        "GUM_SPIN_SPINNER_FOREGROUND": colors["accent"],
        "GUM_SPIN_SPINNER_BACKGROUND": colors["background"],
        "GUM_SPIN_TITLE_FOREGROUND": colors["foreground"],
        "GUM_SPIN_TITLE_BACKGROUND": colors["background"],
    }
    return env


# Kept for callers/tests that look at the non-colour flags; the palette itself
# is supplied through GUM_* environment variables from gum_environment().
GUM_LIST = []
GUM_INPUT = []
GUM_CONFIRM = []


class Cancelled(Exception):
    """Ctrl+C, or a terminal that went away."""


class BackToSummary(Exception):
    """Esc during the medium check: show the answers again."""


def char_width(char):
    if unicodedata.combining(char) or unicodedata.category(char) in ("Cc", "Cf", "Mn", "Me"):
        return 0
    return 2 if unicodedata.east_asian_width(char) in "WF" else 1


def width(text):
    return sum(map(char_width, text))


def human_bytes(size):
    value = float(max(size, 0))
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if value < 1024 or unit == "TB":
            return f"{value:.0f} {unit}" if unit == "B" else f"{value:.1f} {unit}"
        value /= 1024
    return f"{value:.1f} TB"


def cut(text, columns):
    if width(text) <= columns:
        return text
    kept, used = "", 1
    for char in text:
        used += char_width(char)
        if used > columns:
            break
        kept += char
    return kept.rstrip() + "…"


def wrap(text, columns):
    lines, line = [], ""
    for word in text.split():
        if line and width(line) + 1 + width(word) > columns:
            lines.append(line)
            line = word
        else:
            line = f"{line} {word}" if line else word
    return [cut(item, columns) for item in (*lines, line) if item]


def plain(text):
    """For sorting: small letters without accents."""
    text = unicodedata.normalize("NFD", text.lower().replace("đ", "d"))
    return "".join(char for char in text if not unicodedata.combining(char))


def accepts_progress(check):
    """Whether a check function takes the optional progress callback."""
    try:
        parameters = inspect.signature(check).parameters.values()
    except (TypeError, ValueError):
        return False
    return any(parameter.name == "progress" or parameter.kind == parameter.VAR_KEYWORD
               for parameter in parameters)


class Screen:
    def __init__(self, text, source=None, target=None):
        self.text = text
        self.source = (source or sys.stdin).fileno()
        self.target = (target or sys.stderr).fileno()
        self.first, self.intro = False, ""
        self.pending = bytearray()
        self.drawn = None
        self.progress_at = 0.0
        self.progress_started = None
        self.install_state = (0, 1, "")
        self.mono = "NO_COLOR" in os.environ or os.environ.get("TERM", "").startswith(("vt1", "vt2", "vt3"))
        self.theme_colors = load_theme_colors()
        self.styles = MONO_STYLES if self.mono else styles_for_theme(self.theme_colors)
        self.gum_env = {} if self.mono else gum_environment(self.theme_colors)
        self.gum = None if self.mono else shutil.which("gum")

    def __enter__(self):
        self.saved = termios.tcgetattr(self.source)
        try:
            tty.setraw(self.source)
            self.write("\033[?1049h\033[?25l\033[0m\033[2J")
        except BaseException:
            self.__exit__()
            raise
        return self

    def __exit__(self, *_):
        try:
            self.write("\033[0m\033[2J\033[H\033[?25h\033[?1049l")
        except OSError:
            pass
        try:
            termios.tcsetattr(self.source, termios.TCSAFLUSH, self.saved)
        except termios.error:
            pass

    def write(self, text):
        data = text.encode("utf-8", "replace")
        while data:
            data = data[os.write(self.target, data):]

    def cooked_input(self):
        """Give the terminal its normal line settings back while commands run."""
        try:
            termios.tcsetattr(self.source, termios.TCSAFLUSH, self.saved)
        except (termios.error, AttributeError):
            pass

    def size(self):
        try:
            columns, lines = os.get_terminal_size(self.target)
        except OSError:
            columns = lines = 0
        # A serial console does not know its size.
        return (columns, lines) if columns and lines else (80, 24)

    # --- keys -----------------------------------------------------------------
    def byte(self, timeout):
        if not self.pending:
            if not select.select([self.source], [], [], timeout)[0]:
                return None
            try:
                data = os.read(self.source, 1024)
            except OSError:
                data = b""
            if not data:
                raise Cancelled
            self.pending += data
        return self.pending.pop(0)

    def forget_keys(self):
        """Before a question that must not be answered by a key pressed too often."""
        self.pending.clear()
        termios.tcflush(self.source, termios.TCIFLUSH)

    def key(self):
        """A character, or the name of a key; "" for one that means nothing here."""
        while (first := self.byte(RESIZE_POLL)) is None:
            if self.size() != self.drawn:
                return "redraw"
        if first == 3:
            raise Cancelled
        if first == 27:
            return self.escape_key()
        if first >= 0x80:
            data = bytearray([first])
            for _ in range(3 if first >= 0xF0 else 2 if first >= 0xE0 else 1 if first >= 0xC0 else 0):
                following = self.byte(ESCAPE_WAIT)
                if following is None:
                    break
                data.append(following)
            return data.decode("utf-8", "ignore")
        char = chr(first)
        return CONTROL_KEYS.get(char, char if char.isprintable() else "")

    def escape_key(self):
        kind = self.byte(ESCAPE_WAIT)
        if kind is None:
            return "esc"
        if kind == 27:
            self.pending.insert(0, kind)
            return "esc"
        if kind in b"]P_^X":
            self.skip_answer()
            return ""
        if kind not in b"[O":
            return ""
        code = ""
        while (following := self.byte(ESCAPE_WAIT)) is not None:
            code += chr(following)
            # The Linux console sends "[[A" for F1.
            if 0x40 <= following <= 0x7E and code != "[":
                break
        return CSI_KEYS.get(code, "")

    def skip_answer(self):
        """What the terminal says about itself, because gum asked for its colours."""
        previous = 0
        while (following := self.byte(ESCAPE_WAIT)) is not None:
            if following == 7 or (previous, following) == (27, 92):
                break
            previous = following

    # --- drawing --------------------------------------------------------------
    def paint(self, style, text):
        code = self.styles[style]
        return f"\033[{code}m{text}\033[0m" if code and text else text

    def margin(self):
        """(empty columns on the left, columns for text): centered under the logo."""
        columns, _ = self.size()
        left = max((columns - LOGO_WIDTH) // 2, 0) if columns > LOGO_WIDTH + 4 else 1
        return left, max(min(columns - left - 2, CONTENT_WIDTH), 10)

    def centered_line(self, style, text, columns):
        text = cut(text, max(columns, 1))
        pad = max((columns - width(text)) // 2, 0)
        return " " * pad + self.paint(style, text)

    def logo_lines(self, columns, center=True):
        """Tom's mark alone, centered within the columns; no wordmark."""
        if columns < LOGO_MARK_WIDTH:
            return []
        if columns < LOGO_WIDTH:
            pad = " " * max((columns - LOGO_MARK_WIDTH) // 2, 0)
        else:
            outer = max((columns - LOGO_WIDTH) // 2, 0) if center else 0
            pad = " " * (outer + (LOGO_WIDTH - LOGO_MARK_WIDTH) // 2)
        return [pad + self.paint("logo", line) for line in LOGO]

    def draw_screen(self, lines):
        """Draw painted lines centered vertically on a clean screen (resize-safe)."""
        columns, rows = self.size()
        self.drawn = (columns, rows)
        shown = list(lines)[:max(rows, 1)]
        top = max((rows - len(shown)) // 2, 0)
        body = [""] * top + shown
        self.write("\033[H" + "".join(line + "\033[K\r\n" for line in body) + "\033[J")

    def tip_line(self, columns, started=None):
        started = self.progress_started if started is None else started
        elapsed = max(time.monotonic() - started, 0.0) if started is not None else 0.0
        key = TIP_KEYS[int(elapsed // 8) % len(TIP_KEYS)]
        return self.text("installer.tui.tip.prefix", tip=self.text(key))

    def progress_bar(self, done, total, columns):
        width = max(min(columns - 8, 44), 12)
        filled = int(width * done / total) if total else width
        pad = " " * max((columns - width) // 2, 0)
        return (pad + self.paint("accent", "━" * filled)
                + self.paint("dim", "─" * (width - filled)))

    def page(self, notes=(), error="", hints=(), table=()):
        """What stands above the question. Returns the lines that are left below it.

        Everything is written over the screen before, without clearing it first,
        so that nothing flickers between two questions."""
        self.drawn = self.size()
        lines = self.drawn[1]
        left, columns = self.margin()
        rows = []
        if lines >= LOGO_FROM and columns >= LOGO_WIDTH:
            rows += [("", ""), *(("", line) for line in self.logo_lines(columns, center=False)), ("", "")]
            rows += [("", line) for line in wrap(self.intro, columns)] if self.intro else []
        else:
            if self.intro:
                rows += [("header", line) for line in wrap(self.intro, columns)]
            else:
                rows += [("", line) for line in self.logo_lines(columns, center=False)]
        if hints:
            keys = " · ".join(self.text(f"installer.tui.key.{name}") for name in hints if name != "back" or not self.first)
            rows += [("dim", line) for line in wrap(keys, columns)]
        rows.append(("", ""))
        if table:
            rows += [("", line) for line in self.table_lines(table, columns)] + [("", "")]
        for note in notes:
            rows += [("", line) for line in wrap(note, columns)] + [("", "")]
        if error:
            rows += [("error", line) for line in wrap(error, columns)[:4]] + [("", "")]
        rows = rows[:max(lines - 4, 1)]
        self.write("\033[H" + "".join(f"{' ' * left}{self.paint(style, line)}\033[K\r\n" for style, line in rows) + "\033[J")
        self.top = len(rows)
        return lines - len(rows)

    @staticmethod
    def table(rows, columns):
        """Two columns in a frame; long values go on in the next line."""
        names = max(width(name) for name, _ in rows)
        values = max(min(max(width(value) for _, value in rows), columns - names - 7), 8)
        line = lambda first, middle, last: first + "─" * (names + 2) + middle + "─" * (values + 2) + last  # noqa: E731
        shown = [line("╭", "┬", "╮")]
        for index, (name, value) in enumerate(rows):
            for part, text in enumerate(wrap(value, values) or [""]):
                label = "" if part else name
                shown.append(f"│ {label}{' ' * (names - width(label))} │ {text}{' ' * (values - width(text))} │")
            if index == 0:
                shown.append(line("├", "┼", "┤"))
        return [*shown, line("╰", "┴", "╯")]

    def gum_table(self, rows):
        """A summary table drawn by gum with Tom's theme tokens; None on failure."""
        if not self.gum:
            return None
        data = "".join("\t".join(str(cell).replace("\t", " ").replace("\n", " ") for cell in row) + "\n"
                       for row in rows)
        try:
            done = subprocess.run(
                [self.gum, "table", "-s", "\t", "-p"], input=data, text=True,
                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                env={**os.environ, **self.gum_env})
        except OSError:
            return None
        if done.returncode != 0 or not done.stdout.strip():
            return None
        return [line.rstrip() for line in done.stdout.splitlines()]

    def table_lines(self, rows, columns):
        lines = self.gum_table(rows)
        if lines and max(width(ANSI_RE.sub("", line)) for line in lines) <= columns:
            return lines
        return self.table(rows, columns)

    def below(self, rows):
        """Draw (style, text) rows under the page. A text may have several parts."""
        left = " " * self.margin()[0]
        shown = "\r\n".join(left + "".join(self.paint(style, text) for style, text in row) + "\033[K" for row in rows)
        self.write(f"\033[{self.top + 1};1H{shown}\033[J")

    def message(self, text):
        self.page()
        self.below([[("", text)]])

    def greeter(self, tagline, action, hint):
        """The welcome screen: centered Tom logo, tagline and clear install action."""
        while True:
            columns, rows = self.size()
            lines = []
            if columns >= LOGO_MARK_WIDTH and rows >= len(LOGO) + 7:
                lines += self.logo_lines(columns)
            lines += ["", self.centered_line("question", tagline, columns), ""]
            lines.append(self.centered_line("button", f"  {action}  ", columns))
            if hint:
                lines.append(self.centered_line("dim", hint, columns))
            self.draw_screen(lines)
            key = self.key()
            if key == "redraw":
                continue
            if key in ("enter", " "):
                return
            if key == "esc":
                continue

    def poll_progress_keys(self):
        """During a long check: Ctrl+C cancels, Esc goes back to the answers."""
        if not self.pending:
            if not select.select([self.source], [], [], 0)[0]:
                return
            try:
                data = os.read(self.source, 1024)
            except OSError:
                data = b""
            if not data:
                raise Cancelled
            self.pending += data
        if 3 in self.pending:
            self.pending.clear()
            raise Cancelled
        if self.pending and self.pending[0] == 27:
            complete = len(self.pending) > 1 and self.pending[1] in b"[O"
            back = len(self.pending) == 1 or not complete
            self.pending.clear()
            if back:
                raise BackToSummary
        else:
            self.pending.clear()

    def progress(self, title, done, total):
        """The centered medium-check progress/status screen with percentage, bytes and tip."""
        self.poll_progress_keys()
        now = time.monotonic()
        total = max(int(total or 0), 0)
        done = max(0, min(int(done or 0), total)) if total else 0
        finished = not total or done >= total
        if not (done == 0 or finished) and self.progress_at and now - self.progress_at < 0.05:
            return
        self.progress_at = now
        if self.progress_started is None or done == 0:
            self.progress_started = now
        columns, rows = self.size()
        percent = int(done * 100 / total) if total else 100
        detail = self.text("installer.tui.checking_progress", done=human_bytes(done),
                           total=human_bytes(total), percent=percent)
        lines = []
        if columns >= LOGO_WIDTH and rows >= len(LOGO) + 8:
            lines += self.logo_lines(columns)
            lines.append("")
        lines += [self.centered_line("question", title, columns), ""]
        lines.append(self.progress_bar(done, total, columns))
        lines.append(self.centered_line("dim", detail, columns))
        lines += ["", self.centered_line("dim", self.tip_line(columns), columns)]
        self.draw_screen(lines)

    def install_status(self, event, step="", index=0, total=1):
        """Draw the install progress/status screen while execute_plan runs."""
        now = time.monotonic()
        if event == "start":
            self.install_state = (0, max(total, 1), "")
            self.progress_started = now
        if event == "step":
            self.install_state = (max(index, 0), max(total, 1), step)
            self.progress_started = self.progress_started or now
        if event == "done":
            self.install_state = (1, 1, "done")
        current, count, name = self.install_state
        columns, rows = self.size()
        self.drawn = (columns, rows)
        label = {
            "done": self.text("installer.tui.install.done"),
            "": self.text("installer.tui.install.starting"),
        }.get(name)
        if label is None:
            label = self.text("installer.tui.install.step." + name) if name in STEP_KEYS else name
        percent = int(current * 100 / count) if count else 0
        detail = self.text("installer.tui.install.progress", done=current, total=count, percent=percent)
        lines = []
        if columns >= LOGO_WIDTH and rows >= len(LOGO) + 8:
            lines += self.logo_lines(columns)
            lines.append("")
        lines += [self.centered_line("question", self.text("installer.tui.install.title"), columns), ""]
        lines.append(self.centered_line("header", label, columns))
        lines.append(self.progress_bar(current, count, columns))
        lines.append(self.centered_line("dim", detail, columns))
        lines.append(self.centered_line("dim", self.text("installer.tui.install.details"), columns))
        lines += ["", self.centered_line("dim", self.tip_line(columns), columns)]
        self.draw_screen(lines)

    # --- gum ------------------------------------------------------------------
    def ask_gum(self, *arguments):
        """(status, answer) of a question that gum asks below the page; status 0 is
        an answer, 1 is Esc or "no". None if gum does not work here."""
        command = [self.gum, *arguments[:1], f"--padding=0 0 0 {self.margin()[0]}", *arguments[1:]]
        try:
            done = subprocess.run(command, stdin=self.source, stdout=subprocess.PIPE, stderr=self.target,
                                  env={**os.environ, **self.gum_env})
        except OSError:
            done = None
        if done and done.returncode == 130:
            raise Cancelled
        if done is None or done.returncode not in (0, 1):
            self.gum = None
            return None
        return done.returncode, done.stdout.decode("utf-8", "replace").removesuffix("\n")

    def gum_list(self, heading, options, current, room):
        columns = self.margin()[1] - 4
        height = max(min(LIST_LINES, len(options), room - 4), 1)
        # In --selected a comma separates names.
        chosen = next((cut(option.text, columns).replace(",", "\\,") for option in options if option.id in current), "")
        result = self.ask_gum(
            "choose", *GUM_LIST, f"--height={height}", f"--header={heading}", "--label-delimiter=\t",
            *([f"--selected={chosen}"] if chosen else []), "--",
            *(f"{cut(option.text, columns)}\t{option.id}" for option in options))
        if result is None:
            return None
        return BACK if result[0] else [result[1]]

    # --- questions ------------------------------------------------------------
    @staticmethod
    def label(option):
        return f"{option.text} - {option.reason}" if option.reason else option.text

    @staticmethod
    def move(key, cursor, enabled):
        """The next cursor among the enabled indexes, or None if this key does not move."""
        if not enabled or cursor not in enabled:
            return None
        place = enabled.index(cursor)
        steps = {"up": (place - 1) % len(enabled), "down": (place + 1) % len(enabled), "pageup": place - LIST_LINES,
                 "pagedown": place + LIST_LINES, "home": 0, "end": len(enabled) - 1}
        if key not in steps:
            return None
        return enabled[max(0, min(steps[key], len(enabled) - 1))]

    def draw_list(self, heading, options, cursor, marked, room, query=""):
        """`marked` is None for a list of which only one is chosen."""
        columns = self.margin()[1]
        height = max(min(LIST_LINES, room - 4), 1)
        page = (cursor or 0) // height
        rows = [[("header", line)] for line in wrap(heading, columns)]
        if query:
            rows.append([("dim", "  " + query)])
        for index, option in list(enumerate(options))[page * height:(page + 1) * height]:
            sign = "" if marked is None else "- " if option.reason else "✓ " if option.id in marked else "• "
            text = cut(sign + self.label(option), columns - 2)
            here = index == cursor
            style = "dim" if option.reason else "cursor" if here or marked and option.id in marked else ""
            rows.append([("cursor", "> ") if here else ("", "  "), (style, text)])
        pages = (len(options) + height - 1) // height
        if pages > 1:
            rows += [[], [("", "  "), *(("" if number == page else "dim", "•") for number in range(pages))]]
        self.below(rows)

    def pick(self, heading, options, marked, several, notes, error, hints, searchable=False):
        """The ids that are chosen, or BACK."""
        enabled = [index for index, option in enumerate(options) if not option.reason]
        marked = {option.id for option in options if option.id in marked and not option.reason}
        cursor = next((index for index in enabled if options[index].id in marked and not several), enabled[0] if enabled else None)
        query = ""
        while True:
            room = self.page(notes, error, hints)
            # In gum 2.0 Space does not mark, so lists of several are drawn here.
            if self.gum and not several and not searchable and len(enabled) == len(options):
                answer = self.gum_list(heading, options, marked, room)
                if answer is BACK and self.first:
                    continue
                if answer is not None:
                    return answer
            self.draw_list(heading, options, cursor, marked if several else None, room, query if searchable else "")
            key = self.key()
            if searchable and not several and (key == "backspace" or len(key) == 1):
                query = query[:-1] if key == "backspace" else query + key
                if query:
                    wanted = plain(query)
                    found = next((index for index in enabled if plain(self.label(options[index])).startswith(wanted)
                                  or any(word.startswith(wanted) for word in
                                         plain(self.label(options[index])).replace("-", " ").split())), None)
                    if found is None:
                        found = next((index for index in enabled if wanted in plain(self.label(options[index]))), None)
                    if found is not None:
                        cursor = found
                continue
            moved = self.move(key, cursor, enabled)
            if moved is not None:
                cursor = moved
                query = ""
            elif key == "esc" and not self.first:
                return BACK
            elif key == "enter" and (several or cursor is not None):
                return [option.id for option in options if option.id in marked] if several else [options[cursor].id]
            elif key == " " and several and cursor is not None:
                marked ^= {options[cursor].id}

    def choose(self, heading, options, current, notes=(), error="", searchable=False):
        """One of the options, or BACK."""
        answer = self.pick(heading, options, {current}, False, notes, error, ("choose", "back", "cancel"), searchable)
        return answer if answer is BACK else answer[0]

    def mark(self, heading, options, current, notes=()):
        """Any number of the options, or BACK."""
        return self.pick(heading, options, set(current), True, notes, "", ("mark", "next", "back", "cancel"))

    def type(self, prompt, hint="", notes=(), error="", hidden=False):
        """A line of text, or BACK."""
        value = ""
        while True:
            self.page(notes, error, ("next", "back", "cancel"))
            columns = self.margin()[1]
            if self.gum:
                result = self.ask_gum("input", *GUM_INPUT, f"--prompt={prompt}> ", f"--placeholder={hint}", "--char-limit=0",
                                      f"--width={max(columns - width(prompt) - 4, 5)}", *(["--password"] if hidden else []))
                if result and result[0] and self.first:
                    continue
                if result:
                    return BACK if result[0] else result[1]
            shown = "•" * len(value) if hidden else value
            while width(shown) > columns - width(prompt) - 4:
                shown = shown[1:]
            self.below([[("header", f"{prompt}> "), ("", shown), ("", "█"), ("dim", "" if value else cut(hint, 40))]])
            key = self.key()
            if key == "enter":
                return value
            if key == "esc" and not self.first:
                return BACK
            if key == "backspace":
                # A letter and the accents that were typed after it go together.
                while value and unicodedata.combining(value[-1]):
                    value = value[:-1]
                value = value[:-1]
            elif key == "clear":
                value = ""
            elif len(key) == 1 or key and not key.isascii():
                value += key

    def confirm(self, question, yes, no, default, notes=(), error="", table=()):
        """Whether the answer is yes. Esc is a no."""
        answer = default
        while True:
            self.page(notes, error, (), table)
            if self.gum:
                result = self.ask_gum("confirm", *GUM_CONFIRM, f"--default={str(default).lower()}",
                                      f"--affirmative={yes}", f"--negative={no}", question)
                if result:
                    return result[0] == 0
            self.below([
                *([("question", line)] for line in wrap(question, self.margin()[1])), [],
                [("button" if answer else "other", f"   {yes}   "), ("", "  "), ("other" if answer else "button", f"   {no}   ")]])
            key = self.key()
            if key in ("left", "right", "up", "down"):
                answer = not answer
            elif key == "enter":
                return answer
            elif key == "esc":
                return False


Step = namedtuple("Step", "name active ask")
Result = namedtuple("Result", "info passphrase pin")


class Wizard:
    """The questions in their order. Esc goes back, and an answer can be changed
    at the end without giving the others again."""

    def __init__(self, core, screen, cfg, supplied, generate_uuids, this_computer, check):
        self.core, self.screen, self.cfg, self.supplied = core, screen, cfg, supplied
        self.generate_uuids, self.this_computer, self.check = generate_uuids, this_computer, check
        self.check_reports = accepts_progress(check)
        self.initial = copy.deepcopy(cfg)
        self.offers = core.Offers(cfg)
        self.advanced, self.passphrase, self.pin, self.hash_file = False, None, None, None
        self.answered = set()
        cfg.setdefault("luks", {})
        if "profile" not in supplied:
            cfg["profile"] = "recommended"
        core.always_encrypt(cfg, supplied)
        encrypted = lambda: cfg["encrypt"]  # noqa: E731
        self.steps = [
            self.step("language", self.language),
            self.step("workspace", self.workspace),
            self.step("luks_unlock", self.unlock, lambda: encrypted() and this_computer and core.tpm2_offered(cfg)),
            self.step("disk", self.disk),
            self.step("user", self.user),
            Step("password", lambda: not self.initial.get("password_hash_file"), self.password),
            Step("passphrase", lambda: this_computer and encrypted() and not cfg.get("luks_passphrase_file"),
                 self.ask_passphrase),
            Step("pin", lambda: this_computer and encrypted() and cfg["luks"].get("unlock") == "tpm2-pin"
                 and not cfg.get("luks_tpm2_pin_file"), self.ask_pin),
        ]

    def step(self, name, ask, active=lambda: True):
        return Step(name, lambda: name not in self.supplied and active(), ask)

    def tr(self, key, **values):
        return self.core.tr(key, **values)

    def prompt(self, name):
        """The question of the line-based installer, without its colon."""
        return self.tr("installer.prompt." + name).rstrip(": ")

    # --- the order of the questions ---------------------------------------------
    def welcome(self):
        hint = f"{self.tr('installer.tui.key.install')} · {self.tr('installer.tui.key.cancel')}"
        self.screen.greeter(self.tr("installer.tui.welcome.tagline"),
                            self.tr("installer.tui.welcome.action"), hint)

    def run(self):
        try:
            self.welcome()
            return self.walk()
        except BaseException:
            self.forget_hash()
            raise

    def walk(self):
        end = len(self.steps)
        index, changing = self.following(-1), False
        while True:
            if index == end:
                outcome = self.finish()
                if isinstance(outcome, Result):
                    return outcome
                changing = outcome is not BACK
                index = outcome if changing else self.previous(end)
                continue
            step = self.steps[index]
            self.screen.intro = self.tr("installer.tui.intro." + ("disk" if step.name == "disk" else "setup"))
            self.screen.first = not changing and self.previous(index) == index
            answer = step.ask()
            if answer is not BACK:
                self.answered.add(step.name)
                index = self.unanswered() if changing else self.following(index)
            elif changing and step.name in self.answered:
                index = self.unanswered()
            else:
                index = self.previous(index)

    def following(self, index):
        return next((i for i in range(index + 1, len(self.steps)) if self.steps[i].active()), len(self.steps))

    def previous(self, index):
        return next((i for i in range(index - 1, -1, -1) if self.steps[i].active()), index)

    def unanswered(self):
        return next((i for i, step in enumerate(self.steps) if step.active() and step.name not in self.answered),
                    len(self.steps))

    # --- questions ----------------------------------------------------------------
    def choose(self, heading, options, current, read=None, notes=(), searchable=False):
        """Ask until `read` accepts the answer; the other answers stay."""
        error = ""
        while True:
            answer = self.screen.choose(heading, options, current, notes, error, searchable)
            if answer is BACK or read is None:
                return answer
            try:
                return read(answer)
            except self.core.InstallerError as exc:
                error, current = str(exc), answer

    def keep(self, key, answer):
        if answer is BACK:
            return BACK
        self.cfg[key] = answer
        return None

    def yes_no(self, heading, current):
        """A list rather than a confirmation, where Esc would be a no."""
        option = self.core.choices.Option
        answer = self.choose(heading, [option("yes", self.tr("installer.tui.yes")), option("no", self.tr("installer.tui.no"))],
                             "yes" if current else "no")
        return BACK if answer is BACK else answer == "yes"

    def language(self):
        answer = self.choose(self.prompt("language"), self.core.language_options(), self.cfg["language"],
                             notes=[self.tr("installer.tui.language_note")], searchable=True)
        if answer is BACK:
            return BACK
        self.cfg["language"] = os.environ["TOM_LANG"] = answer
        return None

    def workspace(self):
        answer = self.choose(self.prompt("workspace"), self.core.workspace_options(), self.cfg["workspace"])
        if answer is BACK:
            return BACK
        self.cfg["workspace"] = answer
        return None

    def module_options(self):
        """By their names; what they are called on the command line does not matter here."""
        options = [option._replace(text=option.text.split(" - ", 1)[1]) for option in self.offers.modules()]
        return sorted(options, key=lambda option: plain(option.text))

    def unlock(self):
        answer = self.yes_no(self.prompt("tpm2_pin"), self.cfg["luks"].get("unlock") == "tpm2-pin")
        if answer is BACK:
            return BACK
        self.cfg["luks"]["unlock"] = "tpm2-pin" if answer else "passphrase"
        if not answer:
            self.pin = None
            self.answered.discard("pin")
        return None

    def disk(self):
        disks = self.core.disk_options() if self.this_computer else []
        if any(not disk.reason for disk in disks):
            first = next(disk.id for disk in disks if not disk.reason)
            current = self.cfg["disk"] if "disk" in self.answered else first
            return self.keep("disk", self.choose(self.tr("installer.tui.title.disk"), disks, current, read=self.core.read_disk))
        return self.typed("disk", self.core.read_disk, [f"{disk.text} - {disk.reason}" for disk in disks])

    def user(self):
        return self.typed("user", self.core.read_user)

    def typed(self, name, read, notes=()):
        error = ""
        while True:
            answer = self.screen.type(self.tr("installer.tui.label." + name), self.tr("installer.tui.empty", default=self.cfg[name]),
                                      notes, error)
            if answer is BACK:
                return BACK
            try:
                return self.keep(name, read(answer.strip() or self.cfg[name]))
            except self.core.InstallerError as exc:
                error = str(exc)

    def secret(self, kind, check):
        """Ask twice, until both are the same. Esc at the second one returns to the first."""
        error = ""
        notes = [self.tr("installer.tui.note." + kind)]
        if self.this_computer and not self.cfg["keymap"].startswith("us"):
            notes.append(self.tr("installer.tui.us_keys", keymap=self.cfg["keymap"]))
        while True:
            first = self.screen.type(self.tr("installer.tui.label." + kind), notes=notes, error=error, hidden=True)
            if first is BACK:
                return BACK
            try:
                check(first)
            except self.core.InstallerError as exc:
                error = str(exc)
                continue
            second = self.screen.type(self.tr("installer.tui.repeat." + kind), notes=notes, hidden=True)
            if second == first:
                return first
            error = "" if second is BACK else self.tr("installer.error.repeat")

    def password(self):
        answer = self.secret("password", self.core.check_password)
        if answer is BACK:
            return BACK
        self.forget_hash()
        self.cfg["password_hash_file"] = self.hash_file = self.core.hash_password(answer)
        return None

    def forget_hash(self):
        if self.hash_file:
            try:
                os.unlink(self.hash_file)
            except OSError:
                pass
            self.hash_file = None

    def ask_passphrase(self):
        answer = self.secret("passphrase", self.core.check_passphrase)
        self.passphrase = None if answer is BACK else answer
        return answer if answer is BACK else None

    def ask_pin(self):
        answer = self.secret("pin", self.core.check_tpm2_pin)
        self.pin = None if answer is BACK else answer
        return answer if answer is BACK else None

    # --- the end ----------------------------------------------------------------
    def disk_text(self):
        disks = self.core.disk_options() if self.this_computer else []
        return next((disk.text for disk in disks if disk.id == self.cfg["disk"]), self.cfg["disk"])

    def answer_text(self, name):
        """The answer to one question, in words."""
        cfg, tr = self.cfg, self.tr

        def named(options, value):
            return next((option.text.split(" - ")[0] for option in options if option.id == value), str(value))

        if name in ("password", "passphrase", "pin"):
            return "********"
        if name in ("browser", "terminal", "font"):
            return named(self.offers.options(name), cfg[name])
        if name == "shell":
            return cfg["advanced"]["shell"]
        if name == "preset":
            return self.preset_name(cfg["advanced"].get("preset", "custom"))
        if name in ("tools", "modules"):
            chosen = cfg["advanced"]["tools"] if name == "tools" else [
                option.text for option in self.module_options() if option.id in cfg["modules"]]
            return ", ".join(chosen) or tr("installer.tui.none")
        return {
            "language": lambda: named(self.core.language_options(), cfg["language"]),
            "workspace": lambda: named(self.core.workspace_options(), cfg["workspace"]),
            "profile": lambda: named(self.core.profile_options()[0], cfg["profile"]),
            "luks_unlock": lambda: "PIN + TPM" if cfg["luks"].get("unlock") == "tpm2-pin" else tr("installer.tui.no"),
            "disk": self.disk_text,
        }.get(name, lambda: str(cfg[name]))()

    def preset_name(self, preset_id):
        if preset_id == "custom" or preset_id not in [item["id"] for item in self.offers.table[choices.PRESET]["options"]]:
            return self.tr("installer.tui.preset.custom")
        return self.tr("installer.preset." + preset_id)

    def summary(self):
        """The rows of the table at the end."""
        cfg, text, tr = self.cfg, self.answer_text, self.tr
        encryption = tr("installer.encryption") + (", PIN + TPM" if cfg["luks"].get("unlock") == "tpm2-pin" else "")
        auto = cfg["encrypt"] and cfg["luks"].get("unlock") != "tpm2" and cfg["autologin"] is not False
        preset = cfg["advanced"].get("preset", "custom")
        tools = cfg["advanced"]["tools"]
        tools_text = text("tools")
        if preset != "none":
            tools_text = (self.preset_name(preset) + ": " + tools_text) if tools else self.preset_name(preset)
        rows = [
            ("language", text("language")),
            ("workspace", text("workspace")),
            ("apps", ", ".join([text("browser"), text("terminal"), text("font")])),
            ("shell", cfg["advanced"]["shell"]),
            ("tools", tools_text),
            ("profile", text("profile")),
            *([("modules", text("modules"))] if cfg["profile"] == "custom" else []),
            ("disk", self.disk_text()),
            ("encrypt", encryption if cfg["encrypt"] else tr("installer.tui.no")),
            ("user", cfg["user"]),
            ("login", tr("installer.tui.login." + ("auto" if auto else "password"))),
        ]
        return [(tr("installer.tui.field"), tr("installer.tui.value")),
                *((tr("installer.tui.label." + name), value) for name, value in rows)]

    def finish(self):
        """Show the answers. Returns a Result, BACK, or the index of a question to ask again."""
        error = ""
        while True:
            self.screen.intro, self.screen.first = self.tr("installer.tui.title.summary"), False
            changeable = [step for step in self.steps if step.active()]
            if not self.screen.confirm(
                    self.tr("installer.tui.right"), self.tr("installer.tui.install" if self.this_computer else "installer.tui.plan"),
                    self.tr("installer.tui.change" if changeable else "installer.tui.cancel"), not error,
                    error=error, table=self.summary()):
                error = ""
                if not changeable:
                    raise Cancelled
                picked = self.screen.choose(self.tr("installer.tui.title.change"), [
                    self.core.choices.Option(step.name, f"{self.tr('installer.tui.label.' + step.name)}: {self.answer_text(step.name)}")
                    for step in changeable], changeable[0].name)
                if picked is not BACK:
                    return next(index for index, step in enumerate(self.steps) if step.name == picked)
                continue
            final = copy.deepcopy(self.cfg)
            if final["profile"] != "custom" and "modules" not in self.supplied:
                final["modules"] = []
            self.core.complete(final, self.supplied, self.generate_uuids)
            self.screen.message(self.tr("installer.tui.checking"))
            try:
                if self.check_reports:
                    def report(done, total):
                        self.screen.progress(self.tr("installer.tui.checking_medium"), done, total)
                    info = self.check(final, progress=report)
                else:
                    info = self.check(final)
            except BackToSummary:
                error = ""
                continue
            except self.core.InstallerError as exc:
                error = str(exc)
                continue
            if self.this_computer and not self.confirm_erase(self.core.notices(info)):
                error = ""
                continue
            self.cfg.clear()
            self.cfg.update(final)
            return Result(info, self.passphrase, self.pin)

    def confirm_erase(self, notices):
        self.screen.forget_keys()
        self.screen.intro = self.tr("installer.tui.intro.disk")
        return self.screen.confirm(
            self.tr("installer.tui.title.erase", disk=self.disk_text()), self.tr("installer.tui.erase_yes"),
            self.tr("installer.tui.erase_no"), False, notes=notices, error=self.tr("installer.tui.erase_warning"))


def collect(core, cfg, supplied, generate_uuids, this_computer, check, after=None):
    """Ask everything on the whole screen. Raises Cancelled for Ctrl+C."""
    with Screen(core.tr) as screen:
        result = Wizard(core, screen, cfg, supplied, generate_uuids, this_computer, check).run()
        return after(screen, result) if after is not None else result
