#!/usr/bin/env python3
"""Checks the STEP viewer core on files made here, damaged files, limits, cancelling and random damage.

ctest runs it as stl2stp.step_viewer. With --public DIR (see core/tools/step-viewer) it also measures
large public files and writes a table; --only-mutations tests more random damage.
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


def mutate_all(run, bases, out, mutations, first=0):
    """Random damage inside the data: references, numbers, keywords."""
    folder = out / "mutations"
    folder.mkdir(exist_ok=True)
    bases = [path.read_bytes() for path in bases]

    def mutate(seed):
        rng = random.Random(seed)
        data = bases[seed % len(bases)]
        if seed % 4:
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
        path = folder / ("%d.step" % seed)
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
        path = folder / ("%s_%d.step" % (what.split()[0], i))
        path.write_bytes(data[:found[i].start()] + new + data[found[i].end():])
        status = run.load(path, "--threads", 1, timeout=30)["status"]
        if status not in BAD:
            path.unlink()
        return i, status

    with concurrent.futures.ThreadPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
        bad = [r for r in pool.map(attempt, range(len(found))) if r[1] in BAD]
    run.expect(len(found) > 100 and not bad, "each of %d %s: %s" % (len(found), what, bad or "no crash"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--probe", type=pathlib.Path, required=True)
    parser.add_argument("--samples-tool", type=pathlib.Path, required=True)
    parser.add_argument("--cli", type=pathlib.Path, required=True)
    parser.add_argument("--work", type=pathlib.Path, required=True)
    parser.add_argument("--public", type=pathlib.Path, help="directory filled by fetch_samples.sh")
    parser.add_argument("--mutations", type=int, default=300)
    parser.add_argument("--first-seed", type=int, default=0)
    parser.add_argument("--only-mutations", action="store_true")
    arguments = parser.parse_args()
    out = arguments.work
    out.mkdir(parents=True, exist_ok=True)
    run = Runner(arguments.probe)
    quiet(arguments.samples_tool, out)
    if not arguments.only_mutations:
        check_files(run, out, arguments.cli)
        check_damage(run, out)
        check_control(run, out)
        if arguments.public:
            measure_public(run, arguments.public, out, arguments.cli)
    bases = [out / "assembly_ap214.step", out / "assembly_ap203.step", DATA / "red_cube_blue_cylinder.step", out / "curved.step"]
    if arguments.public:
        bases = [arguments.public / n / (n + ".step") for n in ("as1_ap214", "nist_ftc06_ap203", "cadquery_colors")]
    if not arguments.only_mutations:
        small = out / "assembly_ap214.step"
        break_one_by_one(run, small, out, "references missing", rb"(?<=[(, ])#[0-9]+", b"$")
        break_one_by_one(run, small, out, "lists empty", rb"(?<=[,( ])\(\s*[^()\s][^()]*\)", b"()")
        break_one_by_one(run, small, out, "numbers zero", rb"(?<=[(, ])-?[0-9][0-9.]*(E[-+]?[0-9]+)?(?=[,)])", b"0.")
    mutate_all(run, bases, out, arguments.mutations, arguments.first_seed)
    print("\n%d problem(s)" % len(run.problems))
    return 1 if run.problems else 0


if __name__ == "__main__":
    sys.exit(main())
