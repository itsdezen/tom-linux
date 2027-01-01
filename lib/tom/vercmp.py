#!/usr/bin/env python3
"""Compare pacman package versions the way libalpm's vercmp does.

Pure Python so repository checks work on hosts without pacman. `vercmp(a, b)`
returns -1, 0 or 1 for full `[epoch:]version[-release]` strings and
`satisfies()` evaluates a dependency constraint such as `foo<2`.
"""

import re

CONSTRAINT_RE = re.compile(r"^([^<>=]+?)(?:(<=|>=|=|<|>)(.+))?$")


def _is_alnum(char):
    return char.isascii() and char.isalnum()


def _segment(text, start, numeric):
    end = start
    while end < len(text) and text[end].isascii() and (
        text[end].isdigit() if numeric else text[end].isalpha()
    ):
        end += 1
    return end


def rpmvercmp(a, b):
    """Port of libalpm's rpmvercmp() for one version or release component."""
    if a == b:
        return 0
    i = j = 0
    while i < len(a) and j < len(b):
        start_i, start_j = i, j
        while i < len(a) and not _is_alnum(a[i]):
            i += 1
        while j < len(b) and not _is_alnum(b[j]):
            j += 1
        if i >= len(a) or j >= len(b):
            break
        if i - start_i != j - start_j:
            return -1 if i - start_i < j - start_j else 1
        numeric = a[i].isdigit()
        end_i = _segment(a, i, numeric)
        end_j = _segment(b, j, numeric)
        if end_j == j:
            # Segments of different types: numeric is newer than alphabetic.
            return 1 if numeric else -1
        left, right = a[i:end_i], b[j:end_j]
        if numeric:
            left, right = int(left), int(right)
        if left != right:
            return -1 if left < right else 1
        i, j = end_i, end_j
    rest_a, rest_b = a[i:], b[j:]
    if not rest_a and not rest_b:
        return 0
    # A remaining alphabetic segment marks a pre-release (1.0rc1 < 1.0).
    if (not rest_a and not rest_b[0].isalpha()) or (rest_a and rest_a[0].isalpha()):
        return -1
    return 1


def parse_evr(value):
    epoch, version = "0", value
    head, sep, tail = value.partition(":")
    if sep and (head.isdigit() or not head):
        epoch, version = head or "0", tail
    version, sep, release = version.rpartition("-")
    if not sep:
        version, release = release, None
    return epoch, version, release


def vercmp(a, b):
    if a == b:
        return 0
    epoch_a, version_a, release_a = parse_evr(a)
    epoch_b, version_b, release_b = parse_evr(b)
    result = rpmvercmp(epoch_a, epoch_b) or rpmvercmp(version_a, version_b)
    if not result and release_a and release_b:
        result = rpmvercmp(release_a, release_b)
    return result


def parse_constraint(text):
    """Split `name`, `name=1` or `name>=1:2-3` into (name, operator, version)."""
    match = CONSTRAINT_RE.match(text.strip())
    if not match:
        raise ValueError(f"invalid package constraint: {text!r}")
    return match.group(1), match.group(2), match.group(3)


def satisfies(version, operator, wanted):
    if operator is None:
        return True
    if not version:
        return False
    result = vercmp(version, wanted)
    return {
        "=": result == 0, "<": result < 0, ">": result > 0,
        "<=": result <= 0, ">=": result >= 0,
    }[operator]
