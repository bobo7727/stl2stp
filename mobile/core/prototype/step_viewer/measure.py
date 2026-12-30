#!/usr/bin/env python3
"""Measures the prototype on public samples, own exports and damaged files. See run.sh."""
import argparse
import concurrent.futures
import json
import math
import pathlib
import random
import re
import struct
import subprocess
import sys

INCH = 25.4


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


class Runner:
    def __init__(self, arguments):
        self.probe = arguments.build / "step-scene-probe"
        self.cli = next(p for p in (arguments.build / "core" / "stl2stp-cli", arguments.build / "stl2stp-cli") if p.exists())
        self.problems = []

    def load(self, path, *options, timeout=170):
        try:
            done = subprocess.run([str(self.probe), *map(str, options), str(path)], stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, timeout=timeout)
        except subprocess.TimeoutExpired:
            return {"status": "TIMEOUT", "code": None}
        if done.returncode < 0:
            return {"status": "CRASH", "code": done.returncode}
        result = json.loads(done.stdout.decode("utf-8", "replace").splitlines()[0])
        result.update(code=done.returncode, note=done.stderr.decode("utf-8", "replace").strip())
        return result

    def expect(self, condition, text):
        print(("PASS  " if condition else "FAIL  ") + text)
        if not condition:
            self.problems.append(text)


def mutate_all(run, sample, out, mutations, first=0):
    """Random damage inside the data: references, numbers, keywords."""
    folder = out / "mutations"
    folder.mkdir(exist_ok=True)
    bases = [sample("as1_ap214").read_bytes(), sample("nist_ftc06_ap203").read_bytes(), sample("cadquery_colors").read_bytes()]

    def mutate(seed):
        rng = random.Random(seed)
        data = bases[seed % len(bases)]
        if seed % 4:
            # Valid syntax, wrong content: other or missing references, absurd numbers, other types.
            start = data.index(b"DATA;")
            head, body = data[:start], data[start:]
            for _ in range(rng.choice((1, 4, 20))):
                pattern, choices = rng.choice((
                    (rb"(?<=[(,])#[0-9]+", (b"$", b"*", b"#999999", None)),
                    (rb"(?<=[(,])-?[0-9]+\.[0-9]*(E[-+]?[0-9]+)?", (b"0.", b"-1.", b"1.E300", b"1.E-300", b"$")),
                    (rb"(?<=[(,])[0-9]+(?=[,)])", (b"0", b"-1", b"99999", b"2")),
                    (rb"(?<==)\s*[A-Z_0-9]+(?=\s*\()", (None,)),
                    (rb"\(#[0-9]+(,#[0-9]+)+\)", (b"()", b"$"))))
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
        r = run.load(path, "--threads", 1, timeout=60)
        if r["status"] not in ("CRASH", "TIMEOUT"):
            path.unlink()
        return seed, r["status"]

    counts = {}
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for seed, status in pool.map(mutate, range(first, first + mutations)):
            counts.setdefault(status, []).append(seed)
    summary = ", ".join("%s %d" % (k, len(v)) for k, v in sorted(counts.items()))
    run.expect(not counts.get("CRASH") and not counts.get("TIMEOUT"), "%d randomly damaged files: %s %s" % (
        mutations, summary, {k: counts[k] for k in ("CRASH", "TIMEOUT") if k in counts} or ""))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--build", type=pathlib.Path, required=True)
    parser.add_argument("--samples", type=pathlib.Path, required=True)
    parser.add_argument("--out", type=pathlib.Path, required=True)
    parser.add_argument("--quick", action="store_true", help="skip files over 20 MB and most mutations")
    parser.add_argument("--mutations", type=int, help="number of randomly damaged files (default 300, quick 40)")
    parser.add_argument("--first-seed", type=int, default=0)
    parser.add_argument("--only-mutations", action="store_true")
    arguments = parser.parse_args()
    out = arguments.out
    out.mkdir(parents=True, exist_ok=True)
    run = Runner(arguments)
    sample = lambda name: arguments.samples / name / (name + ".step")

    if arguments.only_mutations:
        mutate_all(run, sample, out, arguments.mutations or 300, arguments.first_seed)
        return 1 if run.problems else 0

    # Files made here: our own exports and a true one-inch cube.
    own = {}
    for name, make in (("own_cube", lambda p: cube_stl(p, 20)), ("own_2k", lambda p: sphere_stl(p, 32, 32)),
                       ("own_50k", lambda p: sphere_stl(p, 158, 158))):
        make(out / (name + ".stl"))
        own[name] = out / (name + ".step")
        if not own[name].exists():  # 50k faces take minutes; reuse an earlier export
            partial = out / (name + ".part.step")
            subprocess.run([str(run.cli), "convert", str(out / (name + ".stl")), str(partial)], check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            partial.replace(own[name])
    cube_stl(out / "one.stl", 1)
    subprocess.run([str(run.cli), "convert", str(out / "one.stl"), str(out / "one_mm.step")], check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    text = (out / "one_mm.step").read_text()
    metric = "( LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.MILLI.,.METRE.) )"
    assert text.count(metric) == 1, "unexpected unit entity in our export"
    text = text.replace(metric, "( CONVERSION_BASED_UNIT('INCH',#900001) LENGTH_UNIT() NAMED_UNIT(#900002) )")
    extra = ("#900001=LENGTH_MEASURE_WITH_UNIT(LENGTH_MEASURE(25.4),#900003);\n"
             "#900002=DIMENSIONAL_EXPONENTS(1.,0.,0.,0.,0.,0.,0.);\n"
             "#900003=( LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.MILLI.,.METRE.) );\n")
    head, tail = text.rsplit("ENDSEC;", 1)
    (out / "one_inch.step").write_text(head + extra + "ENDSEC;" + tail)

    files = [("one-inch cube", out / "one_inch.step", (INCH,) * 3), ("own export, 12 faces", own["own_cube"], (20,) * 3),
             ("own export, 2k faces", own["own_2k"], None), ("own export, 50k faces", own["own_50k"], None)]
    files += [(n, sample(n), None) for n in ("cube_mm", "cube_inch", "cadquery_colors", "nist_ctc01_ap242", "nist_ctc02_ap242",
                                            "nist_ftc06_ap203", "nist_ftc08_tess", "as1_ap203", "as1_ap214", "minisb")]
    if not arguments.quick:
        files += [(n, sample(n), None) for n in ("stealthburner", "rpi4b", "voron_legacy")]
    rows = []
    for name, path, known in files:
        megabytes = path.stat().st_size / 1e6
        result = run.load(path)
        if megabytes < 15 and name != "nist_ftc08_tess" and result["status"] == "ok":
            exact = run.load(path, "--measure", "--library-healing").get("exact_mm")
        else:
            exact = None
        reference = known or exact
        error = max(abs(a - b) for a, b in zip(result["size_mm"], reference)) if reference and "size_mm" in result else None
        result.update(name=name, file_mb=megabytes, error_mm=error)
        rows.append(result)
        print(json.dumps(result), flush=True)
    (out / "results.json").write_text(json.dumps(rows, indent=1))
    table = ["| file | MB | schema | unit | s | 90% s | peak MB | triangles | parts (unique) | colours | faces (failed) | size mm | size error mm |",
             "|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for r in rows:
        if r["status"] != "ok":
            table.append("| %s | %.2f | %s |" % (r["name"], r["file_mb"], r["status"]))
            continue
        table.append("| %s | %.2f | %s | %s | %.2f | %.2f | %.0f | %d | %d (%d) | %d | %d (%d) | %s | %s |" % (
            r["name"], r["file_mb"], r["schema"].split("{")[0].strip()[:24], r["unit"], r["seconds"], r["most_s"], r["peak_mb"],
            r["triangles"], r["parts"], r["unique_parts"], r["colors"], r["faces"], r["failed_faces"],
            " x ".join("%.6g" % v for v in r["size_mm"]), "-" if r["error_mm"] is None else "%.2g" % r["error_mm"]))
    (out / "results.md").write_text("\n".join(table) + "\n")
    print("\n".join(table))

    for r in rows:
        run.expect(r["status"] == "ok", r["name"] + " opens")
        if r["error_mm"] is not None:
            run.expect(r["error_mm"] <= max(0.1, 0.001 * max(r["size_mm"])), "%s size error %.2g mm" % (r["name"], r["error_mm"]))
    by_name = {r["name"]: r for r in rows}
    run.expect(by_name["as1_ap214"]["parts"] == 18 and by_name["as1_ap214"]["unique_parts"] == 5, "as1: 18 placed parts, 5 different")
    run.expect(by_name["cadquery_colors"]["colors"] == 2, "red cube and blue cylinder keep 2 colours")

    # Damaged and unsuitable files must give a reason, never crash.
    whole = sample("as1_ap214").read_bytes()
    middle = len(whole) // 2
    bad = {"empty.step": (b"", "no_geometry"), "text.step": (b"hello\n" * 100, "not_step_or_corrupt"),
           "stl_named.step": ((out / "own_cube.stl").read_bytes(), "not_step_or_corrupt"),
           "cut_in_half.step": (whole[:middle], "truncated"),
           "header_only.step": (b"ISO-10303-21;\nHEADER;\nENDSEC;\nDATA;\nENDSEC;\nEND-ISO-10303-21;\n", None),
           "noise_in_middle.step": (whole[:middle] + bytes(random.Random(1).randrange(256) for _ in range(20000)) + whole[middle + 20000:], None),
           "zeros_in_middle.step": (whole[:middle] + b"\0" * 20000 + whole[middle + 20000:], None)}
    for name, (data, status) in bad.items():
        (out / name).write_bytes(data)
        r = run.load(out / name, timeout=60)
        good = r["status"] == status if status else r["status"] not in ("CRASH", "TIMEOUT")
        run.expect(good, "%s -> %s: %s" % (name, r["status"], r.get("message", "opened, %s triangles, %s of %s faces" % (
            r.get("triangles"), r.get("faces"), r.get("source_faces")))))
    r = run.load(out / "missing.step")
    run.expect(r["status"] == "io", "missing file -> " + str(r.get("message")))
    big = sample("rpi4b") if not arguments.quick else sample("minisb")
    for options, status in ((("--max-file-mb", 5), "too_large"), (("--max-memory-mb", 90), "out_of_memory_budget"),
                            (("--max-triangles", 20000), "too_large")):
        r = run.load(big, *options, timeout=60)
        run.expect(r["status"] == status, "%s %s -> %s after %.1f s: %s" % (*options, r["status"], r.get("seconds", -1), r.get("message")))
    for after in (0.5, 2, 4) if arguments.quick else (1, 5, 8, 11):
        r = run.load(big, "--cancel-after", after, timeout=60)
        run.expect(r["status"] in ("cancelled", "ok"), "cancel at %s s -> %s, %.2f s later" % (after, r["status"], r.get("seconds", 99) - after))
    r = run.load(sample("as1_ap214"), "--repeat", 30, timeout=100)
    run.expect(r["status"] == "ok", "30 loads in one process: " + str(r.get("note")))

    mutate_all(run, sample, out, arguments.mutations or (40 if arguments.quick else 300))
    print("\n%d problem(s)" % len(run.problems))
    return 1 if run.problems else 0


if __name__ == "__main__":
    sys.exit(main())
