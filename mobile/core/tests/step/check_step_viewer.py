#!/usr/bin/env python3
"""Checks the STEP viewer core on files made here, damaged files, limits, cancelling and random damage.

ctest runs it as stl2stp.step_viewer. With --public DIR (see core/tools/step-viewer) it also measures
large public files and writes a table; --part random tests more random damage.
"""
import argparse
import collections
import concurrent.futures
import json
import math
import os
import pathlib
import random
import re
import struct
import subprocess
import sys

INCH = 25.4
DATA = pathlib.Path(__file__).resolve().parent / "data"


def sphere_stl(path, rows, columns, radius=25.0):
    def point(i, j):
        a, b = math.pi * i / rows, 2 * math.pi * (j % columns) / columns
        return (radius * math.sin(a) * math.cos(b), radius * math.sin(a) * math.sin(b), radius * math.cos(a))
    triangles = []
    for i in range(rows):
        for j in range(columns):
            a, b, c, d = point(i, j), point(i + 1, j), point(i + 1, j + 1), point(i, j + 1)
            if i:
                triangles.append((a, b, d))
            if i + 1 < rows:
                triangles.append((b, c, d))
    write_stl(path, triangles)
    return len(triangles)


def cube_stl(path, size):
    v = [(x * size, y * size, z * size) for x in (0, 1) for y in (0, 1) for z in (0, 1)]
    quads = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    write_stl(path, [t for a, b, c, d in quads for t in ((v[a], v[b], v[c]), (v[a], v[c], v[d]))])


def write_stl(path, triangles):
    with open(path, "wb") as f:
        f.write(b"\0" * 80 + struct.pack("<I", len(triangles)))
        for t in triangles:
            f.write(struct.pack("<12fH", 0, 0, 0, *[c for p in t for c in p], 0))


BAD = ("CRASH", "TIMEOUT", "api_rule_broken", "unexpected")


class Runner:
    def __init__(self, probe):
        self.probe = probe
        self.problems = []

    def load(self, path, *options, timeout=60):
        try:
            done = subprocess.run([str(self.probe), *map(str, options), str(path)], stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, timeout=timeout)
        except subprocess.TimeoutExpired:
            return collections.defaultdict(lambda: 0, status="TIMEOUT")
        if done.returncode < 0:
            return collections.defaultdict(lambda: 0, status="CRASH", message="signal %d" % -done.returncode)
        result = json.loads(done.stdout.decode("utf-8", "replace").splitlines()[-1])
        return collections.defaultdict(lambda: 0, result) # a failed load has no numbers

    def expect(self, condition, text):
        print(("PASS  " if condition else "FAIL  ") + text, flush=True)
        if not condition:
            self.problems.append(text)

    def expect_size(self, name, result, size, tolerance=1e-4):
        error = max(abs(a - b) for a, b in zip(result["size_mm"] or (0, 0, 0), size))
        self.expect(error <= tolerance, "%s: %s mm, error %.2g" % (name, result.get("size_mm"), error))


PIECES = [b"(", b")", b",", b";", b"=", b"#", b"'", b".", b"$", b"*", b"/*", b"*/", b"/*/", b"/**/", b"#1", b"#0", b"()", b"(())",
          b"((#1))", b"ENDSEC;", b"DATA;", b"CARTESIAN_POINT", b"-", b"E", b"\\", b'"', b"!", b"&SCOPE", b"ENDSCOPE", b"/#1/", b"\0",
          b"''", b"'\t,", b"'a'b'", b"\\S\\'", b"ENDSTEP; /*", b"\\"]


def mutate_all(run, bases, out, mutations, first=0):
    """Random damage inside the data: references, numbers, keywords, signs, comments, bytes."""
    folder = out / "mutations"
    folder.mkdir(exist_ok=True)
    bases = [path.read_bytes() for path in bases]

    def mutate(seed):
        rng = random.Random(seed)
        data = bases[rng.randrange(len(bases))]
        if seed % 4 == 1:
            # Signs and pieces of text in the wrong place, with comments that must not hide them.
            start = data.index(b"DATA;")
            data = bytearray(data[:start] + rng.choice((b"/* c */\n", b"/*/'*/\n", b"")) + data[start:])
            for _ in range(rng.choice((1, 2, 3, 6, 15))):
                at = rng.randrange(start + 20, len(data) - 40)
                kind = rng.randrange(4)
                if kind == 0:
                    data[at:at] = rng.choice(PIECES)
                elif kind == 1:
                    del data[at:at + rng.randrange(1, 12)]
                elif kind == 2:
                    data[at:at + 1] = rng.choice(PIECES)
                else:
                    source = rng.randrange(start + 20, len(data) - 40)
                    data[at:at] = data[source:source + rng.randrange(2, 120)]
        elif seed % 4:
            # Valid syntax, wrong content: other or missing references, absurd numbers, other types.
            start = data.index(b"DATA;")
            head, body = data[:start], data[start:]
            for _ in range(rng.choice((1, 4, 20))):
                pattern, choices = rng.choice((
                    (rb"(?<=[(, ])#[0-9]+", (b"$", b"*", b"#999999", None)),
                    (rb"(?<=[(, ])-?[0-9]+\.[0-9]*(E[-+]?[0-9]+)?", (b"0.", b"-1.", b"1.E300", b"1.E-300", b"$")),
                    (rb"(?<=[(, ])[0-9]+(?=[,)])", (b"0", b"-1", b"99999", b"2")),
                    (rb"(?<==)\s*[A-Z_0-9]+(?=\s*\()", (None,)),
                    (rb"\(\s*#[0-9]+(\s*,\s*#[0-9]+)+\s*\)", (b"()", b"$"))))
                found = list(re.finditer(pattern, body))
                if not found:
                    continue
                spot = rng.choice(found)
                new = rng.choice(choices)
                body = body[:spot.start()] + (rng.choice(found).group() if new is None else new) + body[spot.end():]
            data = head + body
        else:
            data = bytearray(data)
            for _ in range(rng.choice((1, 5, 40))):
                at = rng.randrange(1000, len(data) - 100)
                kind = rng.randrange(3)
                if kind == 0:
                    data[at] = rng.choice(b"0123456789#(),.$*;-E")
                elif kind == 1:
                    del data[at:at + rng.randrange(1, 60)]
                else:
                    source = rng.randrange(1000, len(data) - 100)
                    data[at:at + 30] = data[source:source + 30]
        path = folder / ("%d.step" % seed) # an external name in it leads nowhere or to this folder
        path.write_bytes(data)
        r = run.load(path, "--threads", 1, timeout=30)
        if r["status"] not in BAD:
            path.unlink()
        return seed, r["status"]

    counts = {}
    with concurrent.futures.ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
        for seed, status in pool.map(mutate, range(first, first + mutations)):
            counts.setdefault(status, []).append(seed)
    summary = ", ".join("%s %d" % (k, len(v)) for k, v in sorted(counts.items()))
    run.expect(not any(counts.get(k) for k in BAD), "%d randomly damaged files: %s %s" % (
        mutations, summary, {k: counts[k] for k in BAD if k in counts} or ""))


def quiet(*command):
    subprocess.run([str(c) for c in command], check=True, stdout=subprocess.DEVNULL)


def replace_once(text, pattern, new):
    changed, count = re.subn(pattern, new, text, count=1)
    assert count == 1, "the writer's output has changed: " + pattern
    return changed


def check_files(run, out, cli):
    """Contents: schema, units, tree, colours, size, orientation of the triangles."""
    for name in ("ap203", "ap214", "ap242", "inch"):
        r = run.load(out / ("assembly_%s.step" % name), "--tree", "--reference")
        run.expect(r["status"] == "ok", "assembly_%s opens: %s" % (name, r.get("message")))
        if r["status"] != "ok":
            continue
        run.expect_size("assembly_" + name, r, (100, 60, 30))
        run.expect_size("assembly_%s, OCCT's own reader" % name, r, r["exact_mm"])
        run.expect(r["unit"] == ("inch" if name == "inch" else "millimetre"), "unit " + r["unit"])
        tree = r["tree"]
        names = [n["name"] for n in tree]
        run.expect(names == ["Assembly", "Plate", "Bolts", "螺栓 M6", "螺栓 M6", "Bolts", "螺栓 M6", "螺栓 M6"], "names %s" % names)
        run.expect([n["parent"] for n in tree] == [-1, 0, 0, 2, 2, 0, 5, 5], "parents")
        bolts = [n for n in tree if n["name"].startswith("螺")]
        places = [[round(c, 6) for c in n["at"]] for n in bolts]
        run.expect(places == [[10, 10, 10], [10, 50, 10], [90, 10, 10], [90, 50, 10]], "bolt positions %s" % places)
        run.expect(len({n["mesh"] for n in bolts}) == 1 and r["parts"] == 5 and r["meshes"] == 2, "repeated bolts share one mesh")
        run.expect(r["colors"] == ["#0000ff", "#00ff00", "#ff0000"], "part and face colours %s" % r["colors"])
        run.expect(abs(r["volume"] - 60251.3) < 300, "triangles face outwards, volume %.0f" % r["volume"])

    r = run.load(out / "one_inch.step")
    run.expect_size("one-inch cube", r, (INCH,) * 3)
    run.expect(r["unit"] == "inch" and r["curved"] == 0 and r["triangles"] == 12, "one-inch cube: unit inch, flat, 12 triangles")
    r = run.load(out / "curved.step")
    run.expect_size("sphere, torus and cone", r, (130, 50, 20), 0.13)
    run.expect(r["curved"] == 1 and abs(r["volume"] / 16152.8 - 1) < 0.01, "curved bodies, volume %.0f" % r["volume"])
    r = run.load(out / "open_shell.step")
    run.expect(r["status"] == "ok" and r["faces"] == 3 and r["triangles"] == 6, "open shell")
    r = run.load(DATA / "red_cube_blue_cylinder.step")
    run.expect_size("CadQuery file in metres", r, (25, 10, 10))
    run.expect(r["unit"] == "metre" and r["colors"] and len(r["colors"]) == 2, "CadQuery: unit metre, 2 colours")

    # Files made by our own converter.
    cube_stl(out / "own_cube.stl", 20)
    sphere_stl(out / "own_2k.stl", 32, 32)
    for name, size, triangles in (("own_cube", (20,) * 3, 12), ("own_2k", (50,) * 3, 1984)):
        quiet(cli, "convert", out / (name + ".stl"), out / (name + ".step"))
        r = run.load(out / (name + ".step"))
        run.expect(r["status"] == "ok" and r["triangles"] == triangles, "%s: %s triangles" % (name, r.get("triangles")))
        run.expect_size(name, r, size)
    text = (out / "assembly_ap214.step").read_text("latin-1")
    unknown = out / "no_unit.step"
    unknown.write_text(re.sub(r"\( GEOMETRIC_REPRESENTATION_CONTEXT\(3\)[^;]*;",
                              "GEOMETRIC_REPRESENTATION_CONTEXT('','',3);", text), "latin-1")
    r = run.load(unknown)
    run.expect(r["status"] == "ok" and r["unit"] == "", "a file without units says so: %r" % r.get("unit"))


def check_damage(run, out):
    """Damaged and unsuitable files give a reason or say what is missing."""
    text = (out / "assembly_ap214.step").read_text("latin-1")
    whole = text.encode("latin-1")
    middle = len(whole) // 2
    noise = bytes(random.Random(1).randrange(256) for _ in range(4000))
    face = replace_once(text, r"(ADVANCED_FACE\('',\(#\d+\)),#\d+", r"\1,$")
    color = replace_once(text, r"(STYLED_ITEM\('[^']*',)\(#\d+\)", r"\1$")
    cases = {
        "empty": (b"", "empty"),
        "text": (b"hello\n" * 100, "format"),
        "stl_named_step": ((out / "own_cube.stl").read_bytes(), "format"),
        "zip": (b"PK\3\4" + whole, "format"),
        "cut_in_half": (whole[:middle], "truncated"),
        "header_only": (b"ISO-10303-21;\nHEADER;\nENDSEC;\nDATA;\nENDSEC;\nEND-ISO-10303-21;\n", "empty"),
        "noise_in_the_middle": (whole[:middle] + noise + whole[middle + 4000:], "format"),
        "zeros_in_the_middle": (whole[:middle] + b"\0" * 4000 + whole[middle + 4000:], "format"),
        "one_bad_face": (face.encode("latin-1"), "partial"),
        "bad_color": (color.encode("latin-1"), "partial"),
    }
    for name, (data, status) in cases.items():
        path = out / ("bad_%s.step" % name)
        path.write_bytes(data)
        r = run.load(path)
        run.expect(r["status"] == status and r["message"], "%s -> %s: %s" % (name, r["status"], r.get("message")))
        if name == "one_bad_face":
            run.expect(r.get("faces") == 10 and r.get("faces_missing") == 1, "one of 10 faces is missing")
        if name == "bad_color":
            run.expect(r.get("colors_missing") == 1 and r.get("parts_ready") == 5 and len(r["colors"]) == 2, "one colour lost, two kept")
    r = run.load(out / "curves_only.step")
    run.expect(r["status"] == "empty", "curves only -> " + r["message"])
    r = run.load(out / "missing.step")
    run.expect(r["status"] == "io", "missing file -> " + r["message"])


def inside(text, extra):
    """Adds entities at the end of the data."""
    end = text.rindex("ENDSEC;")
    return text[:end] + extra + "\n" + text[end:]


def used_ids(text, pattern, count):
    found = re.findall(pattern, text)
    assert len(found) >= count, "the writer's output has changed: " + pattern
    return found[:count]


def stacked_assembly(cube, levels, uses):
    """An assembly in an assembly in an assembly...: each level holds the one below `uses` times."""
    lines = []
    last = max(map(int, re.findall(r"^#(\d+) =", cube, re.M)))

    def add(entity):
        lines.append("#%d = %s;" % (last + len(lines) + 1, entity))
        return last + len(lines)

    def axis(x, y):
        point = add("CARTESIAN_POINT('',(%.1f,%.1f,0.))" % (x, y))
        return add("AXIS2_PLACEMENT_3D('',#%d,#%d,#%d)" % (point, z_axis, x_axis))

    z_axis, x_axis = add("DIRECTION('',(0.,0.,1.))"), add("DIRECTION('',(1.,0.,0.))")
    frame = re.search(r"PRODUCT_DEFINITION\('[^']*','[^']*',#\d+,#(\d+)\)", cube).group(1)
    child = int(re.search(r"#(\d+) = PRODUCT_DEFINITION\(", cube).group(1))
    shape, origin, context = map(int, re.search(
        r"#(\d+) = ADVANCED_BREP_SHAPE_REPRESENTATION\('',\(#(\d+),[^)]*\),\s*#(\d+)\)", cube).groups())
    product_context = re.search(r"= PRODUCT\([^#]*\(#(\d+)\)", cube).group(1)
    for level in range(levels):
        name = add("PRODUCT('L%d','L%d','',(#%s))" % (level, level, product_context))
        definition = add("PRODUCT_DEFINITION('design','',#%d,#%s)" % (add("PRODUCT_DEFINITION_FORMATION('','',#%d)" % name), frame))
        definition_shape = add("PRODUCT_DEFINITION_SHAPE('','',#%d)" % definition)
        own = axis(0, 0)
        places = [axis(k % 2 * 30.0 * (level + 1), k * 40.0) for k in range(uses)]
        parent = add("SHAPE_REPRESENTATION('',(%s),#%d)" % (",".join("#%d" % a for a in [own] + places), context))
        add("SHAPE_DEFINITION_REPRESENTATION(#%d,#%d)" % (definition_shape, parent))
        for k, place in enumerate(places):
            move = add("ITEM_DEFINED_TRANSFORMATION('','',#%d,#%d)" % (origin, place))
            relation = add("( REPRESENTATION_RELATIONSHIP('','',#%d,#%d) REPRESENTATION_RELATIONSHIP_WITH_TRANSFORMATION(#%d) "
                           "SHAPE_REPRESENTATION_RELATIONSHIP() )" % (shape, parent, move))
            use = add("NEXT_ASSEMBLY_USAGE_OCCURRENCE('%d_%d','n','',#%d,#%d,$)" % (level, k, definition, child))
            add("CONTEXT_DEPENDENT_SHAPE_REPRESENTATION(#%d,#%d)" % (relation, add("PRODUCT_DEFINITION_SHAPE('Placement','',#%d)" % use)))
        child, shape, origin = definition, parent, own
    return inside(cube, "\n".join(lines))


def check_texts(run, out):
    """Apostrophes, codes and comments: OCCT gets the names right, and no damage can hide behind them."""
    cube = (out / "one_inch.step").read_bytes()
    folder = out / "texts"
    folder.mkdir(exist_ok=True)
    name_field = re.compile(rb"= PRODUCT\('[^']*','[^']*'")
    block = 1 << 18  # the core reads this much at a time

    def named(text):
        return name_field.sub(lambda _: b"= PRODUCT('1','" + text + b"'", cube, count=1)

    def load(name, data):
        path = folder / (name + ".step")
        path.write_bytes(data)
        return run.load(path, "--tree", timeout=30)

    names = [
        (b"plain", "plain"), (b"front (A'')", "front (A')"), (b"A'', B", "A', B"), (b"''", "'"), (b"''" b"''", "''"),
        (b"it''s", "it's"), (b"''x''", "'x'"),
        (b"Bob's part", "Bob's part"), (b"5' x 3' beam", "5' x 3' beam"), # not doubled, but written by some programs
        (b"\\S\\'' 5", "\u00a7 5"), (b"\\S\\''", "\u00a7"), (b"\\S\\d''s", "\u00e4's"), (b"\\PE\\\\S\\''", "\u0407"),
        (b"\\\\''x", "\\'x"), (b"C:\\''x", "C:\\'x"), (b"C:\\S''x", "C:\\S'x"), (b"C:\\X''x", "C:\\X'x"),
        (b"\\X2\\00E9\\X0\\''s", "\u00e9's"), (b"\\X4\\0001F600\\X0\\''s", "\U0001f600's"), (b"\\X\\E9''s", "\u00e9's"),
        ("\u87ba\u6813 \u00e9''s".encode("utf-8"), "\u87ba\u6813 \u00e9's"),
        (b"/* no comment */", "/* no comment */"), (b"5' /x", "5' /x"), (b"it's/*x*/", "it's/*x*/"), (b"ENDSTEP; x", "ENDSTEP; x"),
    ]
    wrong = []
    for i, (text, expected) in enumerate(names):
        r = load("name_%d" % i, named(text))
        found = [n["name"] for n in r["tree"] or ()]
        if r["status"] != "ok" or r["triangles"] != 12 or found != [expected]:
            wrong.append((text, expected, r["status"], found))
    run.expect(not wrong, "%d names with apostrophes and codes: %s" % (len(names), wrong or "all right"))

    # The same where one block of the file ends and the next starts, for every place it can be cut.
    text = b"front (A'') \\S\\'' Bob's \\X2\\00E9\\X0\\"
    wrong, cuts = [], 0
    whole = named(text).replace(b"('1','" + text + b"'", b"('1',/* c */'" + text + b"' /**/", 1)
    begin, end = whole.index(b"/* c */"), whole.index(b"/**/") + 6
    start = whole.index(b"DATA;") + 5
    for at in range(begin, end):
        fill = block - at - len(b"/**/")
        r = load("cut", whole[:start] + b"/*" + b"-" * fill + b"*/" + whole[start:])
        cuts += 1
        if r["status"] != "ok" or [n["name"] for n in r["tree"]] != ["front (A') \u00a7 Bob's \u00e9"]:
            wrong.append((at - begin, r["status"], r["message"]))
    run.expect(not wrong, "a block ends at each of %d places in and around a name: %s" % (cuts, wrong or "all right"))

    # Statements that crash OCCT, hidden from a check that sees other texts or comments than OCCT.
    start = cube.index(b"DATA;") + 5
    bad = b"\n#90002=CARTESIAN_POINT('',((((1.,2.,3.));\n"
    tricks = {
        "in_the_open": (b"", b""),
        "text_goes_on": (b"\n#90001=DESCRIPTIVE_REPRESENTATION_ITEM('a'b','');", b"#90003=DESCRIPTIVE_REPRESENTATION_ITEM('a'b','');"),
        "end_of_line_word": (b"\nENDSTEP; /*", b"*/"),
        "end_of_line_word_small": (b"\nendstep; /*", b"*/"),
    }
    for name, (before, after) in tricks.items():
        r = load("hidden_" + name, cube[:start] + before + bad + after + cube[start:])
        run.expect(r["status"] == "format", "damage %s -> %s: %s" % (name.replace("_", " "), r["status"], r["message"]))
    wrong = []
    for at in range(9):
        fill = block - start - at - len(b"/**/") - 1
        r = load("cut_word", cube[:start] + b"/*" + b"-" * fill + b"*/\nENDSTEP;" + cube[start:])
        if r["status"] != "format":
            wrong.append((at, r["status"]))
    run.expect(not wrong, "ENDSTEP across two blocks: %s" % (wrong or "always refused"))
    hidden = b"\n#90001=DESCRIPTIVE_REPRESENTATION_ITEM('a'');" + bad + b"#90003=DESCRIPTIVE_REPRESENTATION_ITEM('a'');\n"
    r = load("doubled_at_the_end", cube[:start] + hidden + cube[start:])
    # Two apostrophes do not end a text: the damage is part of the text now, for OCCT too.
    run.expect(r["status"] not in BAD, "damage inside a text -> %s: %s" % (r["status"], r["message"]))

    # The header is read by the same parser.
    header = cube.index(b"HEADER;") + 7
    for name, extra in (("deep", b"\nX(" + b"(" * 80000 + b")" * 80000 + b");\n"), ("open", b"\nX((1);\n"), ("rest", b"\nX(1)(2);\n")):
        r = load("header_" + name, cube[:header] + extra + cube[header:])
        run.expect(r["status"] == "format", "brackets in the header, %s -> %s" % (name, r["status"]))
    r = load("small_letters", cube.replace(b"DATA;", b"data;", 1))
    run.expect(r["status"] == "ok", "data; in small letters -> " + r["status"])
    r = load("small_letters_bad", cube.replace(b"DATA;", b"data;" + bad, 1))
    run.expect(r["status"] == "format", "damage after data; in small letters -> " + r["status"])


def check_review(run, out):
    """Files that once crashed, never returned, or lost something without saying so."""
    cube = (out / "one_inch.step").read_text("latin-1")
    small = (out / "assembly_ap214.step").read_text("latin-1")
    triangles = (out / "tessellated.step").read_text("latin-1")
    folder = out / "review"
    folder.mkdir(exist_ok=True)

    def load(name, text, *options):
        path = folder / (name + ".step")
        path.write_text(text, "latin-1")
        return run.load(path, *options, timeout=30)

    def expect(name, text, status, **numbers):
        r = load(name, text)
        wrong = {k: r[k] for k, v in numbers.items() if r[k] != v}
        run.expect(r["status"] == status and not wrong and (status == "ok" or r["message"]),
                   "%s -> %s: %s %s" % (name, r["status"], r["message"] or "", wrong or ""))

    # Other files are never opened, whether they are missing, damaged or the file itself.
    def outside(name, note):
        r = run.load(out / name, timeout=30)
        run.expect(r["status"] == "empty" and "other files" in str(r["message"]), "%s -> %s: %s" % (note, r["status"], r["message"]))
    other = out / "external_cube.stp"
    outside("external.step", "part in another file")
    good = other.read_bytes()
    other.write_bytes(re.sub(rb"(ADVANCED_FACE\('',\(#\d+\)),#\d+", rb"\1,$", good))
    outside("external.step", "part in a damaged file")
    other.write_bytes(good)
    text = (out / "external.step").read_text("latin-1")
    # A document beside a complete part is not a missing part, whatever its name.
    for name in ("Manual", "drawing.dwg", "Drawing 1.2", "sheet.pdf"):
        for kind in ("reference", "product"):
            definition = re.search(r"#(\d+) = PRODUCT_DEFINITION\(", cube).group(1)
            frame = re.search(r"PRODUCT_DEFINITION\('[^']*','[^']*',#\d+,#(\d+)\)", cube).group(1)
            n = 90000
            if kind == "reference":
                extra = ("#%d = DOCUMENT_TYPE('');\n#%d = DOCUMENT_FILE('%s','',$,#%d,'',$);\n#%d = APPLIED_DOCUMENT_REFERENCE(#%d,'',(#%s));"
                         % (n, n + 1, name, n, n + 2, n + 1, definition))
            else:
                extra = ("#%d = DOCUMENT_TYPE('');\n#%d = DOCUMENT_FILE('%s','',$,#%d,'',$);\n#%d = DOCUMENT('','',$,#%d);\n"
                         "#%d = PRODUCT_DEFINITION_FORMATION('1','',#%s);\n#%d = DOCUMENT_PRODUCT_EQUIVALENCE('equivalence',$,#%d,#%d);\n"
                         "#%d = PRODUCT_DEFINITION_WITH_ASSOCIATED_DOCUMENTS('1','',#%d,#%s,(#%d));\n"
                         "#%d = APPLIED_DOCUMENT_REFERENCE(#%d,'',(#%s));"
                         % (n, n + 1, name, n, n + 2, n, n + 3, re.search(r"#(\d+) = PRODUCT\(", cube).group(1), n + 4, n + 2, n + 3,
                            n + 5, n + 3, frame, n + 1, n + 6, n + 2, definition))
            expect("document_%s_%s" % (kind, name), inside(cube, extra), "ok", triangles=12, external_files_missing=0)
    (out / "external_self.step").write_text(text.replace(other.name, "external_self.step"), "latin-1")
    outside("external_self.step", "a file that names itself")

    # Comments: where they are allowed they change nothing, and they hide nothing from the check.
    broken = replace_once(cube, r"(CARTESIAN_POINT\('',)\(", r"\1((((")
    for i, comment in enumerate(("/* made by X */", "/*/ it's a comment */", "/**/", "/***/", "/* ' */", "/* DATA; */", "/*;(*/")):
        for where in ("DATA;", "ENDSEC;\nEND-ISO", "HEADER;"):
            text = cube.replace(where, comment + "\n" + where, 1)
            assert text != cube
            expect("comment_%d_%s" % (i, where[:4]), text, "ok", triangles=12)
            expect("comment_%d_%s_broken" % (i, where[:4]), broken.replace(where, comment + "\n" + where, 1), "format")
    start, end = cube.index("DATA;") + 5, cube.rindex("ENDSEC;")
    expect("comment_in_data", cube[:start] + "\n/*/'*/" + cube[start:end] + "/*/'*/\n" + cube[end:], "ok", triangles=12)
    expect("comment_around_broken_data", broken.replace("DATA;", "DATA;\n/*/'*/", 1).replace("ENDSEC;\nEND-", "/*/'*/\nENDSEC;\nEND-"), "format")
    expect("comment_between_numbers", replace_once(cube, r"(CARTESIAN_POINT\('',\([^,]*,)", r"\1/* y */"), "ok", triangles=12)
    expect("text_with_comment_marks", replace_once(cube, r"PRODUCT\('[^']*'", "PRODUCT('/* it''s (a) name; */'"), "ok", triangles=12)
    expect("no_data", cube.replace("DATA;", "DATE;", 1), "format")
    expect("comment_never_ends", cube.replace("DATA;", "DATA;/*", 1), "format")

    # A colour by name, without the name
    styled = re.sub(r"DRAUGHTING_PRE_DEFINED_COLOUR\('[a-z]*'\)", "DRAUGHTING_PRE_DEFINED_COLOUR()", small)
    assert styled != small
    for name, value in (("missing", ""), ("null", "$"), ("number", "1.")):
        r = load("colour_" + name, styled.replace("COLOUR()", "COLOUR(%s)" % value))
        run.expect(r["status"] == "partial" and r["colors_missing"] == 1 and r["parts"] == 5, "colour name %s -> %s" % (name, r["status"]))
    expect("colour_red", styled.replace("COLOUR()", "COLOUR('red')"), "ok", parts=5)

    # Brackets
    head = cube[:cube.index("DATA;") + 5]
    expect("brackets_after_brackets", head + "\n#3=E(((),,()))('',(()))(())ENDSEC;\nEND-ISO-10303-21;\n", "format")
    expect("brackets_100000", replace_once(cube, r"(CARTESIAN_POINT\('',)\(([^)]*)\)", r"\1%s\2%s" % ("(" * 100000, ")" * 100000)), "format")

    # Assemblies: deep and wide ones open, absurd ones are refused before they are built.
    for levels, uses, status, parts in ((1, 1, "ok", 1), (100, 1, "ok", 1), (3, 30, "ok", 27000), (14, 2, "ok", 16384),
                                        (30, 2, "too_large", 0), (64, 2, "too_large", 0), (6000, 1, "format", 0)):
        expect("assembly_%dx%d" % (levels, uses), stacked_assembly(cube, levels, uses), status, **({"parts": parts} if parts else {}))
    lines = stacked_assembly(cube, 3, 1)
    first, last = re.findall(r"= NEXT_ASSEMBLY_USAGE_OCCURRENCE\('[^']*','n','',#(\d+),#(\d+),", lines)[0::2]
    r = load("assembly_ring", inside(lines, "#999999 = NEXT_ASSEMBLY_USAGE_OCCURRENCE('r','n','',#%s,#%s,$);" % (last[1], last[0])))
    run.expect(r["status"] not in BAD, "an assembly inside itself -> %s: %s" % (r["status"], r["message"]))

    # A use of a part whose description cannot be read
    lines = stacked_assembly(cube, 1, 1)
    for name, value in (("list", "()"), ("number", "1."), ("missing_entity", "#999999"), ("none", "$"), ("text", "'d'")):
        expect("use_description_" + name, replace_once(lines, r"(= NEXT_ASSEMBLY_USAGE_OCCURRENCE\('[^']*','n',)''", r"\g<1>" + value),
               "ok", parts=1, triangles=12)

    # A byte order mark before the first word, as some editors write it
    (folder / "byte_order_mark.step").write_bytes(b"\xef\xbb\xbf" + cube.encode("latin-1"))
    r = run.load(folder / "byte_order_mark.step", timeout=30)
    run.expect(r["status"] == "ok" and r["triangles"] == 12 and r["schema"], "byte order mark -> %s: %s" % (r["status"], r["message"]))

    # The same body in different parts: one thread per body.
    for i in range(5):
        r = run.load(out / "shared_body.step")
        run.expect(r["status"] == "ok" and r["parts_ready"] == 60, "60 parts share a body, run %d: %s" % (i + 1, r["status"]))

    # Splines whose numbers do not fit together. One of six faces, or an edge of two faces.
    points = used_ids(cube, r"VERTEX_POINT\('',#(\d+)\)", 2)
    a, b = points
    net = "((#%s,#%s),(#%s,#%s))" % (a, b, b, a)
    kinds = {
        "quasi_uniform": "QUASI_UNIFORM_SURFACE('',3,3,%s,.UNSPECIFIED.,.F.,.F.,.F.)" % net,
        "uniform": "UNIFORM_SURFACE('',3,3,%s,.UNSPECIFIED.,.F.,.F.,.F.)" % net,
        "bezier": "BEZIER_SURFACE('',3,3,%s,.UNSPECIFIED.,.F.,.F.,.F.)" % net,
        "degree_0": "QUASI_UNIFORM_SURFACE('',0,1,%s,.UNSPECIFIED.,.F.,.F.,.F.)" % net,
        "degree_huge": "BEZIER_SURFACE('',2000000000,1,%s,.UNSPECIFIED.,.F.,.F.,.F.)" % net,
        "knots": "B_SPLINE_SURFACE_WITH_KNOTS('',1,1,%s,.UNSPECIFIED.,.F.,.F.,.F.,(2,2,2),(2,2),(0.,1.,2.),(0.,1.),.UNSPECIFIED.)" % net,
        "weights": "( BOUNDED_SURFACE() B_SPLINE_SURFACE(1,1,%s,.UNSPECIFIED.,.F.,.F.,.F.) GEOMETRIC_REPRESENTATION_ITEM() "
                   "QUASI_UNIFORM_SURFACE() RATIONAL_B_SPLINE_SURFACE(((1.,1.))) REPRESENTATION_ITEM('') SURFACE() )" % net,
    }
    for name, surface in kinds.items():
        expect("surface_" + name, replace_once(cube, r"PLANE\('',#\d+\)", surface), "partial", faces_missing=1)
    curves = {
        "quasi_uniform": "QUASI_UNIFORM_CURVE('',3,(#%s,#%s),.UNSPECIFIED.,.F.,.F.)" % (a, b),
        "uniform": "UNIFORM_CURVE('',3,(#%s,#%s),.UNSPECIFIED.,.F.,.F.)" % (a, b),
        "bezier": "BEZIER_CURVE('',3,(#%s,#%s),.UNSPECIFIED.,.F.,.F.)" % (a, b),
        "knots": "B_SPLINE_CURVE_WITH_KNOTS('',1,(#%s,#%s),.UNSPECIFIED.,.F.,.F.,(2,2,2),(0.,1.,2.),.UNSPECIFIED.)" % (a, b),
    }
    for name, curve in curves.items():
        r = load("curve_" + name, replace_once(cube, r"LINE\('',#\d+,#\d+\)", curve))
        run.expect(r["status"] == "partial" and r["faces_missing"] >= 1, "curve_%s -> %s: %s" % (name, r["status"], r["message"]))

    # Triangles in the file: numbers that point outside the list of points.
    expect("triangles", triangles, "ok", triangles=12)
    only = replace_once(triangles, r"= ADVANCED_BREP_SHAPE_REPRESENTATION\('',\((#\d+),#\d+,", r"= TESSELLATED_SHAPE_REPRESENTATION('',(\1,")
    only = replace_once(only, r"(= TESSELLATED_SOLID\('',\([^)]*\)),#\d+\)", r"\1,$)")
    r = load("triangles_only", only)
    run.expect(r["status"] not in BAD, "triangles without exact faces -> %s, %s triangles" % (r["status"], r["triangles"]))
    lists = list(re.finditer(r"= TRIANGULATED_FACE\(.*?;", triangles, re.S))
    assert len(lists) == 6
    for number in (0, -1, 5, 99999, 2000000000):
        for name, base in (("exact", triangles), ("only", only)):
            face = next(re.finditer(r"= TRIANGULATED_FACE\(.*?;", base, re.S))
            changed = re.sub(r"\(\s*\((\d+),(\d+),(\d+)\)", "((%d,\\2,\\3)" % number, face.group(), count=1)
            assert changed != face.group()
            r = load("triangle_%s_%d" % (name, number), base[:face.start()] + changed + base[face.end():])
            run.expect(r["status"] in (("ok",) if name == "exact" else ("partial", "empty")),
                       "point %d in a triangle (%s) -> %s, %s triangles" % (number, name, r["status"], r["triangles"]))

    # Parts that end up without any face are counted and stay in the list.
    bad = "B_SPLINE_SURFACE_WITH_KNOTS('',1,1,%s,.UNSPECIFIED.,.F.,.F.,.F.,(2,2,2),(2,2),(0.,1.,2.),(0.,1.),.UNSPECIFIED.)"
    a, b = used_ids(small, r"VERTEX_POINT\('',#(\d+)\)", 2)
    bolt = next(re.findall(r"#\d+", s) for s in re.findall(r"CLOSED_SHELL\('',\(([^)]*)\)\)", small) if s.count("#") == 3)
    text = small
    for face in bolt:
        surface = re.search(r"^%s = ADVANCED_FACE\('',\([^)]*\),\s*(#\d+)" % face, text, re.M).group(1)
        text = replace_once(text, r"(?m)^%s = [^;]*;" % surface, "%s = %s;" % (surface, bad % ("((#%s,#%s),(#%s,#%s))" % (a, b, b, a))))
    r = load("lost_parts", text, "--tree")
    run.expect(r["status"] == "partial" and r["parts_failed"] == 4 and r["faces_missing"] == 3 and len(r["tree"] or ()) == 8,
               "four bolts without a face -> %s: %s" % (r["status"], r["message"]))

    # The flag of a face's outline does not turn the face inside out.
    r = load("outline_flags", re.sub(r"(FACE_(?:OUTER_)?BOUND\('',#\d+,)\.F\.", r"\1.T.", cube))
    run.expect(r["status"] == "ok" and abs(r["volume"] / INCH ** 3 - 1) < 1e-6, "outline flags changed: volume %s" % r["volume"])


def check_control(run, out):
    """Limits, cancelling, leaving, parts before the end, no growth."""
    big = out / "heavy.step"
    r = run.load(big)
    seconds = r["seconds"]
    run.expect(r["status"] == "ok" and r["parts_ready"] == 400, "400 bodies in %.1f s, %.0f MB" % (seconds, r["peak_mb"]))
    run.expect(r["early"] >= 200, "%d of 400 parts could be drawn before the end" % r["early"])
    base = run.load(out / "one_inch.step")["peak_mb"]
    for options, status in ((("--max-file-mb", 1), "too_large"), (("--max-memory-mb", int(base) + 8), "memory"),
                            (("--max-triangles", 20000), "too_large")):
        r = run.load(big, *options)
        run.expect(r["status"] == status, "%s %s -> %s: %s" % (*options, r["status"], r["message"]))
    for share in (0.05, 0.2, 0.4, 0.7):
        after = seconds * share
        r = run.load(big, "--cancel-after", after)
        late = r["seconds"] - after
        run.expect(r["status"] == "cancelled" and late < 2, "cancel after %.2f s -> %s, %.2f s later" % (after, r["status"], late))
        r = run.load(big, "--abandon-after", after)
        run.expect(r["status"] == "cancelled" and r["destroy_s"] < 0.1 and r["seconds"] < 2,
                   "leave after %.2f s: free after %.4f s, ended %.2f s later" % (after, r["destroy_s"], r["seconds"]))
    for name in ("alone", "together"): # the first model is loaded long before five conversions are done
        r = run.load(out / "one_inch.step" if name == "alone" else big, "--convert", out / "own_2k.stl", out / "convert.step")
        run.expect(r["status"] == "ok", "conversions during a load (%s): %s" % (name, r["status"]))
        (out / "convert.step").replace(out / ("convert_%s.step" % name))
    same = (out / "convert_alone.step").read_bytes() == (out / "convert_together.step").read_bytes()
    run.expect(same, "converted files are the same with and without a load at the same time")
    r = run.load(out / "assembly_ap214.step", "--repeat", 30)
    run.expect(r["status"] == "ok" and r["sampled_peak_mb"] < r["first_peak_mb"] + 15,
               "30 loads in one process: %.0f MB, then %.0f MB" % (r["first_peak_mb"], r["sampled_peak_mb"]))


def measure_public(run, folder, out, cli):
    names = ["cube_mm", "cube_inch", "nist_ctc01_ap242", "nist_ctc02_ap242", "nist_ftc06_ap203", "nist_ftc08_tess", "as1_ap203",
             "as1_ap214", "minisb", "stealthburner", "rpi4b", "voron_legacy"]
    files = [(name, folder / name / (name + ".step")) for name in names]
    slow = out / "own_50k.step" # 50k faces take minutes to write; an earlier export is reused
    if not slow.exists():
        sphere_stl(out / "own_50k.stl", 158, 158)
        quiet(cli, "convert", out / "own_50k.stl", out / "own_50k.part.step")
        (out / "own_50k.part.step").replace(slow)
    rows = ["| file | MB | unit | s | 90% s | peak MB | triangles | parts (different) | colours | faces (missing) | size mm | error mm |",
            "|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for name, path in [("own export, 50k faces", slow)] + files:
        megabytes = path.stat().st_size / 1e6
        r = run.load(path, timeout=170)
        run.expect(r["status"] in ("ok", "partial"), "%s opens: %s" % (name, r.get("message")))
        if "size_mm" not in r:
            continue
        error = "-"
        if megabytes < 15 and name != "nist_ftc08_tess":
            exact = run.load(path, "--reference", timeout=170)["exact_mm"]
            error = max(abs(a - b) for a, b in zip(r["size_mm"], exact))
            run.expect(error <= max(0.1, 0.001 * max(exact)), "%s size error %.2g mm" % (name, error))
            error = "%.2g" % error
        rows.append("| %s | %.2f | %s | %.2f | %.2f | %.0f | %d | %d (%d) | %d | %d (%d) | %s | %s |" % (
            name, megabytes, r["unit"], r["seconds"], r["most_s"], r["peak_mb"], r["triangles"], r["parts"], r["meshes"],
            len(r["colors"]), r["faces"], r["faces_missing"], " x ".join("%.6g" % v for v in r["size_mm"]), error))
    (out / "results.md").write_text("\n".join(rows) + "\n")
    print("\n".join(rows))


def break_one_by_one(run, base, out, what, pattern, new):
    """Changes every match in a small assembly, one at a time: finds what random damage misses."""
    data = base.read_bytes()
    folder = out / "one_by_one"
    folder.mkdir(exist_ok=True)
    found = list(re.compile(pattern).finditer(data, data.index(b"DATA;")))

    def attempt(i):
        path = folder / ("%s_%s_%d.step" % (base.stem, what.replace(" ", "_"), i))
        path.write_bytes(data[:found[i].start()] + new + data[found[i].end():])
        status = run.load(path, "--threads", 1, timeout=30)["status"]
        if status not in BAD:
            path.unlink()
        return i, status

    with concurrent.futures.ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
        bad = [r for r in pool.map(attempt, range(len(found))) if r[1] in BAD]
    run.expect(len(found) > 10 and not bad, "%s, each of %d %s: %s" % (base.stem, len(found), what, bad or "no crash"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--probe", type=pathlib.Path, required=True)
    parser.add_argument("--samples-tool", type=pathlib.Path, required=True)
    parser.add_argument("--cli", type=pathlib.Path, required=True)
    parser.add_argument("--work", type=pathlib.Path, required=True)
    parser.add_argument("--public", type=pathlib.Path, help="directory filled by fetch_samples.sh")
    parser.add_argument("--mutations", type=int, default=1500)
    parser.add_argument("--first-seed", type=int, default=0)
    parser.add_argument("--part", choices=("files", "damage", "random"), help="only these checks; the parts can run at the same time")
    arguments = parser.parse_args()
    out = arguments.work
    out.mkdir(parents=True, exist_ok=True)
    run = Runner(arguments.probe)
    quiet(arguments.samples_tool, out)
    part = arguments.part
    if part in (None, "files"):
        check_files(run, out, arguments.cli)
        check_damage(run, out)
        check_texts(run, out)
        check_review(run, out)
        check_control(run, out)
        if arguments.public:
            measure_public(run, arguments.public, out, arguments.cli)
    if part in (None, "damage"):
        small = out / "assembly_ap214.step"
        reference, whole = rb"(?<=[(, ])#[0-9]+", rb"(?<=[(, ])[0-9]+(?=[,)])"
        filled = rb"(?<=[,( ])\(\s*[^()\s][^()]*\)"
        break_one_by_one(run, small, out, "references missing", reference, b"$")
        break_one_by_one(run, small, out, "lists empty", filled, b"()")
        break_one_by_one(run, small, out, "numbers zero", rb"(?<=[(, ])-?[0-9][0-9.]*(E[-+]?[0-9]+)?(?=[,)])", b"0.")
        for name in ("tessellated", "spline"):
            for what, pattern, new in (("references missing", reference, b"$"), ("whole numbers huge", whole, b"99999"),
                                       ("whole numbers zero", whole, b"0"), ("lists empty", filled, b"()")):
                break_one_by_one(run, out / (name + ".step"), out, what, pattern, new)
    if part in (None, "random"):
        bases = [out / name for name in ("assembly_ap214.step", "assembly_ap203.step", "curved.step", "tessellated.step",
                                         "spline.step", "external.step", "one_inch.step")] + [DATA / "red_cube_blue_cylinder.step"]
        if arguments.public:
            bases = [arguments.public / n / (n + ".step") for n in ("as1_ap214", "nist_ftc06_ap203", "cadquery_colors")]
        mutate_all(run, bases, out, arguments.mutations, arguments.first_seed)
    print("\n%d problem(s)" % len(run.problems))
    return 1 if run.problems else 0


if __name__ == "__main__":
    sys.exit(main())
