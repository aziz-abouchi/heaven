#!/usr/bin/env python3
"""Bounded, string-aware parenthesis checker; retained as the migration oracle."""
from __future__ import annotations

import sys

MAX_SOURCE_BYTES = 1024 * 1024


def check_bytes(path: str, source: bytes) -> tuple[bool, str]:
    depth = 0
    line = 1
    col = 1
    quoted = False
    escaped = False
    comment = False
    i = 0

    while i < len(source):
        byte = source[i]
        if comment:
            if byte == 10:
                comment = False
                line += 1
                col = 1
            else:
                col += 1
            i += 1
            continue

        if quoted:
            if escaped:
                escaped = False
            elif byte == 92:
                escaped = True
            elif byte == 34:
                quoted = False
            if byte == 10:
                line += 1
                col = 1
            else:
                col += 1
            i += 1
            continue

        if byte == 45 and i + 1 < len(source) and source[i + 1] == 45:
            comment = True
            i += 2
            col += 2
            continue
        if byte == 34:
            quoted = True
        elif byte == 40:
            depth += 1
        elif byte == 41:
            if depth == 0:
                return False, f"{path}:{line}:{col}: ')' non appariée"
            depth -= 1

        if byte == 10:
            line += 1
            col = 1
        else:
            col += 1
        i += 1

    if quoted:
        return False, f"{path}: erreur: chaîne non terminée"
    if depth:
        return False, f"{path}: déséquilibre — manque {depth} ')'"
    return True, f"{path}: OK"


def check(path: str) -> bool:
    try:
        with open(path, "rb") as stream:
            source = stream.read(MAX_SOURCE_BYTES + 1)
    except OSError:
        print(f"{path}: erreur: fichier absent ou illisible")
        return False
    if len(source) > MAX_SOURCE_BYTES:
        print(f"{path}: erreur: fichier dépasse {MAX_SOURCE_BYTES} octets")
        return False
    valid, message = check_bytes(path, source)
    print(message)
    return valid


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("usage: check_parens.py FILE [FILE ...]", file=sys.stderr)
        sys.exit(2)
    sys.exit(0 if all(check(path) for path in sys.argv[1:]) else 1)
