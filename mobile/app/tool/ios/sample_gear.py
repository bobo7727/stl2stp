#!/usr/bin/env python3
"""Write the model shown in the store screenshots: a spur gear with hub and bore.

    python3 sample_gear.py gear.stl

Watertight by construction: one closed (r, z) profile swept once around the
axis, every vertex computed once and shared, so nothing needs repair.
"""

import math
import struct
import sys

TEETH = 20
ROOT, TIP = 29.0, 35.0  # mm, radius at the bottom and top of a tooth
# Fractions of one tooth pitch -> 0 (root) .. 1 (tip); denser on the curved flanks.
TOOTH = ((0.0, 0.0), (0.24, 0.0), (0.29, 0.35), (0.35, 0.7), (0.42, 1.0),
         (0.58, 1.0), (0.65, 0.7), (0.71, 0.35), (0.76, 0.0))


def profile():
    """Closed outline, counter-clockwise in (r, z); r is None on the toothed rim."""
    half = [(7.0, 9.0), (8.0, 10.0), (12.5, 10.0), (13.5, 9.0), (13.5, 4.2), (14.7, 3.0),
            (22.8, 3.0), (24.0, 4.2), (24.0, 5.4), (24.6, 6.0), (None, 6.0)]
    lower = [(r, -z) for r, z in half]
    return lower + half[::-1]


def triangles():
    ring = profile()
    columns = []
    for tooth in range(TEETH):
        for fraction, height in TOOTH:
            angle = 2 * math.pi * (tooth + fraction) / TEETH
            rim = ROOT + (TIP - ROOT) * height
            columns.append([((rim if r is None else r) * math.cos(angle),
                             (rim if r is None else r) * math.sin(angle), z) for r, z in ring])
    result = []
    for i, here in enumerate(columns):
        there = columns[(i + 1) % len(columns)]
        for j in range(len(ring)):
            k = (j + 1) % len(ring)
            result.append((here[j], there[j], there[k]))
            result.append((here[j], there[k], here[k]))
    return result


def stl(tris):
    out = [b"stl2stp sample gear".ljust(80, b" "), struct.pack("<I", len(tris))]
    for a, b, c in tris:
        u, v = [q - p for p, q in zip(a, b)], [q - p for p, q in zip(a, c)]
        n = (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])
        length = math.sqrt(sum(x * x for x in n))
        out.append(struct.pack("<12fH", *(x / length for x in n), *a, *b, *c, 0))
    return b"".join(out)


if __name__ == "__main__":
    with open(sys.argv[1], "wb") as handle:
        handle.write(stl(triangles()))
