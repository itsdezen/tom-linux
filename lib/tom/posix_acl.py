#!/usr/bin/env python3
"""Convert POSIX ACLs between tar text (SCHILY.acl.*) and Linux xattrs.

Tar text looks like `user::rwx,user:lp:rwx:4,group::r-x,mask::rwx,other::r-x`;
the optional fourth field is the numeric id written by libarchive and star.
Linux stores the same list as a little-endian `system.posix_acl_*` xattr.
"""

import struct

XATTR_ACCESS = "system.posix_acl_access"
XATTR_DEFAULT = "system.posix_acl_default"
PAX_KEYS = {"SCHILY.acl.access": XATTR_ACCESS, "SCHILY.acl.default": XATTR_DEFAULT}
USER_OBJ, USER, GROUP_OBJ, GROUP, MASK, OTHER = 0x01, 0x02, 0x04, 0x08, 0x10, 0x20
NO_ID = 0xFFFFFFFF
VERSION = 2
TAGS = {
    "user": (USER_OBJ, USER), "u": (USER_OBJ, USER),
    "group": (GROUP_OBJ, GROUP), "g": (GROUP_OBJ, GROUP),
    "mask": (MASK, None), "m": (MASK, None),
    "other": (OTHER, None), "o": (OTHER, None),
}
NAMES = {USER_OBJ: "user", USER: "user", GROUP_OBJ: "group", GROUP: "group", MASK: "mask", OTHER: "other"}


class AclError(ValueError):
    pass


def validate(entries):
    """Return the entries in kernel order, or fail when the kernel would."""
    entries = sorted(entries, key=lambda entry: (entry[0], entry[2]))
    keys = [(tag, ident) for tag, _perm, ident in entries]
    if len(set(keys)) != len(keys):
        raise AclError("duplicate ACL entry")
    tags = {tag for tag, _perm, _ident in entries}
    if not {USER_OBJ, GROUP_OBJ, OTHER} <= tags:
        raise AclError("ACL lacks an owner, group or other entry")
    if tags & {USER, GROUP} and MASK not in tags:
        raise AclError("ACL with named entries lacks a mask")
    return entries


def parse_permissions(text):
    if len(text) != 3 or any(char not in (want, "-") for char, want in zip(text, "rwx")):
        raise AclError(f"invalid ACL permissions: {text!r}")
    return sum(bit for char, bit in zip(text, (4, 2, 1)) if char != "-")


def parse_id(text):
    if not (text.isascii() and text.isdigit()) or int(text) >= NO_ID:
        raise AclError(f"invalid ACL id: {text!r}")
    return int(text)


def parse_text(text, resolve):
    """Parse tar ACL text; resolve(kind, name) maps a user/group name to an id."""
    entries = []
    for raw in text.replace("\n", ",").split(","):
        item = raw.split("#", 1)[0].strip()
        if not item:
            continue
        fields = item.removeprefix("default:").split(":")
        if fields[0] not in TAGS:
            raise AclError(f"unknown ACL entry: {item!r}")
        plain, named = TAGS[fields[0]]
        if named is None and len(fields) == 2:
            fields.insert(1, "")
        if len(fields) not in (3, 4):
            raise AclError(f"malformed ACL entry: {item!r}")
        perm = parse_permissions(fields[2])
        if not fields[1] and len(fields) == 3:
            entries.append((plain, perm, NO_ID))
            continue
        if named is None:
            raise AclError(f"malformed ACL entry: {item!r}")
        if len(fields) == 4:
            ident = parse_id(fields[3])
        elif fields[1].isascii() and fields[1].isdigit():
            ident = parse_id(fields[1])
        else:
            ident = resolve("user" if named == USER else "group", fields[1])
            if ident is None:
                raise AclError(f"unknown {'user' if named == USER else 'group'} in ACL: {fields[1]}")
        entries.append((named, perm, ident))
    return validate(entries) if entries else []


def encode(entries):
    return struct.pack("<I", VERSION) + b"".join(
        struct.pack("<HHI", tag, perm, ident) for tag, perm, ident in validate(entries)
    )


def decode(value):
    if len(value) < 4 or (len(value) - 4) % 8 or struct.unpack_from("<I", value)[0] != VERSION:
        raise AclError("malformed ACL attribute")
    entries = []
    for tag, perm, ident in struct.iter_unpack("<HHI", value[4:]):
        if tag not in NAMES or perm > 7:
            raise AclError("malformed ACL attribute")
        entries.append((tag, perm, ident if tag in (USER, GROUP) else NO_ID))
    return validate(entries) if entries else []


def is_minimal(entries):
    """True when the mode bits already express the whole ACL."""
    return {tag for tag, _perm, _ident in entries} <= {USER_OBJ, GROUP_OBJ, OTHER}


def to_text(entries):
    """Tar text with numeric ids, so it does not depend on the reader's users."""
    items = []
    for tag, perm, ident in validate(entries):
        bits = "".join(char if perm & bit else "-" for char, bit in zip("rwx", (4, 2, 1)))
        items.append(f"{NAMES[tag]}:{ident}:{bits}:{ident}" if tag in (USER, GROUP) else f"{NAMES[tag]}::{bits}")
    return ",".join(items)
