"""A small terminal screen: what a program that moves the cursor has drawn.

It knows what the installer and gum send, and keeps the colour of each cell.
"""

import re
import unicodedata

SEQUENCE = re.compile(r"\x1b(?:\[([0-9;:?<=>]*)([ -/]*)([@-~])|\][^\x07\x1b]*(?:\x07|\x1b\\)|[PX^_][^\x1b]*\x1b\\|[()*+#%].|[^\[\]PX^_()*+#%])")


class Vt:
    def __init__(self, columns, lines):
        self.resize(columns, lines)
        self.row = self.column = 0
        self.style, self.saved, self.rest, self.last, self.hidden = "", (0, 0), "", " ", False

    def resize(self, columns, lines):
        self.columns, self.lines = columns, lines
        self.cells = [[(" ", "")] * columns for _ in range(lines)]

    def feed(self, text):
        text, place = self.rest + text, 0
        while place < len(text):
            char = text[place]
            if char == "\x1b":
                match = SEQUENCE.match(text, place)
                if not match:
                    break
                if match[3]:
                    self.control(match[1], match[2], match[3])
                elif match[0] == "\x1bM":
                    self.row = max(self.row - 1, 0)
                place = match.end()
                continue
            place += 1
            if char == "\r":
                self.column = 0
            elif char == "\n":
                self.down()
            elif char == "\b":
                self.column = max(self.column - 1, 0)
            elif char == "\t":
                self.column = min(self.column // 8 * 8 + 8, self.columns - 1)
            elif char >= " ":
                self.put(char)
        self.rest = text[place:]

    def down(self):
        if self.row == self.lines - 1:
            self.cells = self.cells[1:] + [[(" ", "")] * self.columns]
        else:
            self.row += 1

    def put(self, char):
        self.last = char
        if unicodedata.combining(char):
            before = max(self.column - 1, 0)
            self.cells[self.row][before] = (self.cells[self.row][before][0] + char, self.cells[self.row][before][1])
            return
        wide = 2 if unicodedata.east_asian_width(char) in "WF" else 1
        if self.column + wide > self.columns:
            self.column = 0
            self.down()
        self.cells[self.row][self.column] = (char, self.style)
        if wide == 2:
            self.cells[self.row][self.column + 1] = ("", self.style)
        self.column += wide

    def erase(self, row, start, end):
        for column in range(max(start, 0), min(end, self.columns)):
            self.cells[row][column] = (" ", "")

    def control(self, given, middle, kind):
        if kind == "m" and not given.startswith((">", "?")):
            self.style = "" if given in ("", "0") else (self.style + ";" if self.style and not given.startswith("0;") else "") + given
            return
        if given.startswith("?"):
            if given == "?25" and kind in "hl":
                self.hidden = kind == "l"
            if given == "?1049" and kind in "hl":
                self.cells = [[(" ", "")] * self.columns for _ in range(self.lines)]
            return
        if middle or given.startswith((">", "<", "=")):
            return
        numbers = [int(item) if item.isdigit() else 0 for item in given.split(";")]
        count = max(numbers[0], 1)
        if kind in "Hf":
            self.row = min(count, self.lines) - 1
            self.column = min(max(numbers[1] if len(numbers) > 1 else 1, 1), self.columns) - 1
        elif kind == "A":
            self.row = max(self.row - count, 0)
        elif kind == "B":
            self.row = min(self.row + count, self.lines - 1)
        elif kind == "C":
            self.column = min(self.column + count, self.columns - 1)
        elif kind == "D":
            self.column = max(self.column - count, 0)
        elif kind in "EF":
            self.row = min(max(self.row + (count if kind == "E" else -count), 0), self.lines - 1)
            self.column = 0
        elif kind in "G`":
            self.column = min(count, self.columns) - 1
        elif kind == "d":
            self.row = min(count, self.lines) - 1
        elif kind == "I":
            self.column = min((self.column // 8 + count) * 8, self.columns - 1)
        elif kind == "Z":
            self.column = max(((self.column + 7) // 8 - count) * 8, 0)
        elif kind == "X":
            self.erase(self.row, self.column, self.column + count)
        elif kind == "b":
            for _ in range(count):
                self.put(self.last)
        elif kind == "K":
            self.erase(self.row, 0 if numbers[0] else self.column, self.column + 1 if numbers[0] == 1 else self.columns)
        elif kind == "J":
            if numbers[0] == 0:
                self.erase(self.row, self.column, self.columns)
                for row in range(self.row + 1, self.lines):
                    self.erase(row, 0, self.columns)
            else:
                for row in range(self.lines if numbers[0] == 2 else self.row):
                    self.erase(row, 0, self.columns)
        elif kind == "P":
            row = self.cells[self.row]
            self.cells[self.row] = (row[:self.column] + row[self.column + count:] + [(" ", "")] * count)[:self.columns]
        elif kind == "@":
            row = self.cells[self.row]
            self.cells[self.row] = (row[:self.column] + [(" ", "")] * count + row[self.column:])[:self.columns]
        elif kind == "L":
            self.cells = (self.cells[:self.row] + [[(" ", "")] * self.columns for _ in range(count)] + self.cells[self.row:])[:self.lines]
        elif kind == "M":
            self.cells = (self.cells[:self.row] + self.cells[self.row + count:] + [[(" ", "")] * self.columns for _ in range(count)])[:self.lines]
        elif kind == "s":
            self.saved = (self.row, self.column)
        elif kind == "u" and not given:
            self.row, self.column = self.saved

    def text(self):
        return "\n".join("".join(char for char, _ in row).rstrip() for row in self.cells)

    def style_of(self, text):
        """The colours of a text on the screen, or None."""
        for row in self.cells:
            line = "".join(char or " " for char, _ in row)
            if text in line:
                return row[line.index(text)][1]
        return None
