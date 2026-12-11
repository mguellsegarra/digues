#!/usr/bin/env python3
"""Builds digues-poll-<version>.xdc, its PNG icon, and digues-apps.json for apps.digues.me."""

import json
import pathlib
import struct
import zipfile
import zlib

VERSION = "1.0.0"
APP_ID = "digues-poll"
DATE = "2026-12-11"
HERE = pathlib.Path(__file__).resolve().parent
DIST = HERE.parent.parent / "dist"


def make_icon_png(size: int = 256) -> bytes:
    """Renders a crisp blue rounded-square poll icon (3 horizontal bars) as an RGBA PNG."""
    rows = []
    # 3 horizontal bars with rounded ends, centered inside the 256x256 icon
    bars = [
        (56, 78, 178, 104),   # top bar (medium)
        (56, 115, 206, 141),  # middle bar (longest)
        (56, 152, 142, 178),  # bottom bar (shortest)
    ]

    def in_pill(x: float, y: float, x0: float, y0: float, x1: float, y1: float) -> bool:
        r = (y1 - y0) / 2.0
        cy = (y0 + y1) / 2.0
        if x0 + r <= x <= x1 - r and y0 <= y <= y1:
            return True
        if (x - (x0 + r)) ** 2 + (y - cy) ** 2 <= r * r:
            return True
        if (x - (x1 - r)) ** 2 + (y - cy) ** 2 <= r * r:
            return True
        return False

    for y in range(size):
        row = bytearray([0])  # filter type 0
        # Subtle vertical blue gradient (#2E9BFF -> #006CE8)
        t = y / (size - 1)
        bg_r = int(46 * (1 - t) + 0 * t)
        bg_g = int(155 * (1 - t) + 108 * t)
        bg_b = int(255 * (1 - t) + 232 * t)
        for x in range(size):
            hit = any(in_pill(x, y, *b) for b in bars)
            if hit:
                row.extend((255, 255, 255, 255))
            else:
                row.extend((bg_r, bg_g, bg_b, 255))
        rows.append(bytes(row))

    raw = b"".join(rows)

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b"")
    )


def main() -> None:
    DIST.mkdir(parents=True, exist_ok=True)
    icon_bytes = make_icon_png(256)
    (HERE / "icon.png").write_bytes(icon_bytes)

    xdc_name = f"{APP_ID}-{VERSION}.xdc"
    icon_name = f"{APP_ID}-{VERSION}.png"
    xdc_path = DIST / xdc_name
    icon_path = DIST / icon_name
    icon_path.write_bytes(icon_bytes)

    with zipfile.ZipFile(xdc_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for filename in ("manifest.toml", "index.html", "icon.png"):
            zf.write(HERE / filename, arcname=filename)

    manifest = [
        {
            "app_id": APP_ID,
            "name": "Poll",
            "category": "tool",
            "date": DATE,
            "size": xdc_path.stat().st_size,
            "description": "Fast polls and quizzes\nCreate anonymous, public, multiple-choice, or quiz polls directly in chat.",
            "cache_relname": xdc_name,
            "icon_relname": icon_name,
        }
    ]
    (DIST / "digues-apps.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"Built {xdc_path} ({xdc_path.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
