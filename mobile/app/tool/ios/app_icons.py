#!/usr/bin/env python3
"""App icon and launch image PNGs, all made from design/icon/icon.png.

  python3 tool/ios/app_icons.py          write them (run from mobile/app)

The master is the approved 1024x1024 artwork (icon.svg is its vector source).
Icons are area-averaged copies of it and stay opaque; the launch image is the
same artwork with rounded corners. Standard library only, so the result is the
same on every machine and test_app_icons.py can compare it pixel by pixel.
"""

import json
import struct
import zlib
from pathlib import Path

APP = Path(__file__).resolve().parents[2]
MASTER = APP.parent / "design/icon/icon.png"
ASSETS = APP / "ios/Runner/Assets.xcassets"
ICONSET = ASSETS / "AppIcon.appiconset"
LAUNCHSET = ASSETS / "LaunchImage.imageset"
LAUNCH_POINTS = 120
CORNER = 0.2237  # corner radius of an iOS icon, as a fraction of its side


def read_png(path):
    """(width, height, channels, rows) of an 8-bit RGB or RGBA PNG."""
    data = Path(path).read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("%s is not a PNG" % path)
    pos, idat, header = 8, b"", None
    while pos < len(data):
        length, kind = struct.unpack(">I4s", data[pos : pos + 8])
        body = data[pos + 8 : pos + 8 + length]
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat += body
        elif kind == b"tRNS":
            raise ValueError("%s has a transparency chunk" % path)
        pos += 12 + length
    width, height, depth, color, _, _, interlace = header
    if depth != 8 or color not in (2, 6) or interlace:
        raise ValueError("%s: only 8-bit RGB/RGBA without interlace" % path)
    bpp = 3 if color == 2 else 4
    stride = width * bpp
    raw = zlib.decompress(idat)
    rows, previous = [], bytearray(stride)
    for y in range(height):
        start = y * (stride + 1)
        mode, row = raw[start], bytearray(raw[start + 1 : start + 1 + stride])
        for i in range(stride):
            a = row[i - bpp] if i >= bpp else 0
            b = previous[i]
            c = previous[i - bpp] if i >= bpp else 0
            if mode == 1:
                row[i] = (row[i] + a) & 255
            elif mode == 2:
                row[i] = (row[i] + b) & 255
            elif mode == 3:
                row[i] = (row[i] + (a + b) // 2) & 255
            elif mode == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                row[i] = (row[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(row)
        previous = row
    return width, height, bpp, rows


def write_png(path, width, height, bpp, rows):
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    # "Up" filter: small files for the gradients of this artwork.
    raw, previous = bytearray(), bytes(width * bpp)
    for row in rows:
        raw.append(2)
        raw.extend((x - y) & 255 for x, y in zip(row, previous))
        previous = row
    header = struct.pack(">IIBBBBB", width, height, 8, 2 if bpp == 3 else 6, 0, 0, 0)
    Path(path).write_bytes(
        b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
        + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
    )


def _spans(source, target):
    """For each target pixel, the source pixels it covers and their weights,
    in units of 1/target of a source pixel (exact integers)."""
    spans = []
    for i in range(target):
        start, end = i * source, (i + 1) * source
        spans.append([(s, min(end, (s + 1) * target) - max(start, s * target))
                      for s in range(start // target, (end - 1) // target + 1)])
    return spans


def resize(rows, source, target):
    """Area-average a square RGB image from source to target pixels."""
    if source == target:
        return [bytearray(r) for r in rows]
    spans = _spans(source, target)
    narrow = []
    for row in rows:
        out = []
        for span in spans:
            r = g = b = 0
            for s, w in span:
                r += row[3 * s] * w
                g += row[3 * s + 1] * w
                b += row[3 * s + 2] * w
            out += (r, g, b)
        narrow.append(out)
    total = source * source
    result = []
    for span in spans:
        acc = [0] * (3 * target)
        for s, w in span:
            acc = [a + v * w for a, v in zip(acc, narrow[s])]
        result.append(bytearray((a + total // 2) // total for a in acc))
    return result


def rounded(rows, size):
    """RGB rows to RGBA with anti-aliased rounded corners."""
    radius, n = size * CORNER, 4
    out = []
    for y in range(size):
        line = bytearray()
        for x in range(size):
            alpha = 255
            if min(x, size - 1 - x) < radius and min(y, size - 1 - y) < radius:
                inside = 0
                for j in range(n):
                    for i in range(n):
                        px, py = x + (i + 0.5) / n, y + (j + 0.5) / n
                        dx = max(radius - px, px - (size - radius), 0)
                        dy = max(radius - py, py - (size - radius), 0)
                        inside += dx * dx + dy * dy <= radius * radius
                alpha = (inside * 255 + n * n // 2) // (n * n)
            line += rows[y][3 * x : 3 * x + 3]
            line.append(alpha)
        out.append(line)
    return out


def outputs():
    """Yield (path, size, channels, rows) for every generated PNG."""
    width, height, bpp, master = read_png(MASTER)
    if (width, height, bpp) != (1024, 1024, 3):
        raise ValueError("the master icon must be a 1024x1024 RGB PNG")
    images = json.loads((ICONSET / "Contents.json").read_text())["images"]
    sizes = {}
    for image in images:
        points = float(image["size"].split("x")[0])
        sizes[image["filename"]] = round(points * int(image["scale"][:-1]))
    for name, size in sorted(sizes.items()):
        yield ICONSET / name, size, 3, resize(master, 1024, size)
    for scale in (1, 2, 3):
        size = LAUNCH_POINTS * scale
        name = "LaunchImage%s.png" % ("" if scale == 1 else "@%dx" % scale)
        yield LAUNCHSET / name, size, 4, rounded(resize(master, 1024, size), size)


if __name__ == "__main__":
    for path, size, bpp, rows in outputs():
        write_png(path, size, size, bpp, rows)
        print("%4d  %s" % (size, path.relative_to(APP)))
