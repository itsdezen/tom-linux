#!/usr/bin/env python3
"""Read a pacman keyring directory (NAME.gpg, NAME-trusted, NAME-revoked).

Only enough OpenPGP is parsed to list user IDs, so builders can tell a release
keyring from the development placeholder without needing gpg. This is not a
signature check: trust decisions stay with gpgv and pacman-key.
"""

import base64
import binascii
import re
from pathlib import Path

TRUSTED_RE = re.compile(r"^([0-9A-F]{40}):([4-6]):$")
PLACEHOLDER_RE = re.compile(
    r"replace before release|development signing key"
    r"|m6c[\s-]?prep\b"
    r"|@(?:[a-z0-9-]+\.)*(?:example\.(?:com|net|org)|example|invalid)(?=[>\s]|$)",
    re.I,
)
USER_ID_TAG = 13
ARMOR_RE = re.compile(
    rb"^-----BEGIN PGP PUBLIC KEY BLOCK-----[ \t]*\n(?P<body>.*?)^-----END PGP PUBLIC KEY BLOCK-----",
    re.M | re.S)


class KeyringError(Exception):
    pass


def dearmor(data):
    """Return a binary keyring; gpgv cannot read an ASCII-armored one.

    Arch Linux ARM ships archlinuxarm.gpg armored. A file can hold several
    blocks, and binary data is returned as it is.
    """
    if data[:1] and data[0] & 0x80:
        return data
    keys = []
    for block in ARMOR_RE.finditer(data.replace(b"\r\n", b"\n")):
        _headers, separator, body = (b"\n" + block["body"]).partition(b"\n\n")
        if not separator:
            raise KeyringError("malformed ASCII-armored keyring")
        lines = [line.strip() for line in body.splitlines() if line.strip()]
        checksum = lines.pop()[1:] if lines and lines[-1].startswith(b"=") else None
        try:
            key = base64.b64decode(b"".join(lines), validate=True)
            expected = None if checksum is None else base64.b64decode(checksum, validate=True)
        except binascii.Error as exc:
            raise KeyringError(f"malformed ASCII-armored keyring: {exc}")
        if not key or (expected is not None and expected != crc24(key)):
            raise KeyringError("damaged ASCII-armored keyring (checksum mismatch)")
        keys.append(key)
    if not keys:
        raise KeyringError("neither a binary nor an ASCII-armored OpenPGP keyring")
    return b"".join(keys)


def crc24(data):
    """Checksum of OpenPGP armor (RFC 9580, 6.1.1)."""
    crc = 0xB704CE
    for byte in data:
        crc ^= byte << 16
        for _ in range(8):
            crc <<= 1
            if crc & 0x1000000:
                crc ^= 0x1864CFB
    return crc.to_bytes(3, "big")


def packets(data):
    """Yield (tag, body) for a binary OpenPGP stream."""
    pos = 0
    try:
        while pos < len(data):
            head = data[pos]
            pos += 1
            if not head & 0x80:
                raise KeyringError("not a binary OpenPGP keyring")
            if head & 0x40:
                tag, first = head & 0x3F, data[pos]
                if first < 192:
                    length, size = first, 1
                elif first < 224:
                    length, size = ((first - 192) << 8) + data[pos + 1] + 192, 2
                elif first == 255:
                    length, size = int.from_bytes(data[pos + 1:pos + 5], "big"), 5
                else:
                    raise KeyringError("unsupported partial OpenPGP packet")
            else:
                tag, kind = (head >> 2) & 0x0F, head & 3
                if kind == 3:
                    raise KeyringError("unsupported indeterminate OpenPGP packet")
                size = 1 << kind
                length = int.from_bytes(data[pos:pos + size], "big")
            pos += size
            if pos + length > len(data):
                raise KeyringError("truncated OpenPGP keyring")
            yield tag, data[pos:pos + length]
            pos += length
    except IndexError:
        raise KeyringError("truncated OpenPGP keyring")


def user_ids(path):
    return [
        body.decode("utf-8", "replace")
        for tag, body in packets(dearmor(Path(path).read_bytes())) if tag == USER_ID_TAG
    ]


def trusted_fingerprints(path):
    fingerprints = []
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        match = TRUSTED_RE.match(line)
        if not match:
            raise KeyringError(f"invalid ownertrust line in {Path(path).name}: {line!r}")
        fingerprints.append(match.group(1))
    if not fingerprints:
        raise KeyringError(f"no trusted keys listed in {Path(path).name}")
    return fingerprints


def placeholder_ids(path):
    """Return the user IDs that mark a keyring as not fit for a release."""
    return [uid for uid in user_ids(path) if PLACEHOLDER_RE.search(uid)]
