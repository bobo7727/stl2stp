# STEP viewer prototype

Turns a STEP file into what a viewer needs: triangles with normals and colours, visible edges, the
assembly tree with names and positions, and real dimensions in millimetres. It uses the OCCT 8.0.1
already used by `stl2stp-core`. It is not part of any app build; nothing outside this directory changes.

```bash
OCCT_ROOT=/path/to/occt-8.0.1 bash run.sh          # everything, including files up to 69 MB
OCCT_ROOT=/path/to/occt-8.0.1 bash run.sh --quick  # skips the largest files
```

Needs CMake 3.16, Ninja, Python 3, curl and clang 10 or GCC 10 (GCC 9 cannot compile OCCT 8.0.1). The
command builds the prototype, downloads the samples, measures them, checks dimensions, damaged files,
limits, cancelling and repeated loading, and prints a table. It writes only to `WORK`
(default `/tmp/stl2stp-step-viewer`) and exits non-zero if a check fails.

One file: `step-scene-probe [--ply out.ply] [--tree] [--threads N] file.step`

## Files

- `step_scene.*`: reading, repairing and meshing. `load()` is the only entry point.
- `step_check.*`: checks the parsed model before conversion, because OCCT follows missing references in
  damaged files and crashes. Damaged faces are left out and counted; damaged structure is refused.
- `main.cpp`, `measure.py`, `fetch_samples.sh`, `run.sh`: the test bench.

## How it differs from the plain OCCT reader

OCCT repairs every body on one thread while reading, which is most of the loading time. Here bodies are read
unrepaired, split into independent pieces, then repaired and meshed on several threads. Solids made only of
flat triangles, such as this project's own exports, are taken over directly.

## Known limits

- A damaged file can still crash or stall OCCT in ways the checks do not cover. An app needs further
  protection (crash marker, time limit).
- A few faces of real files cannot be meshed; they are counted in `failed_faces`.
- PMI, annotations and external references are not displayed.
- `max_memory_bytes` is checked while working, so it can be exceeded briefly.

## Samples

Downloaded with fixed checksums, never stored in this repository.

| Sample | Origin | Terms |
|---|---|---|
| `nist_*` | [NIST MBE PMI test files](https://www.nist.gov/document/nist-pmi-step-files) | [NIST licence](https://www.nist.gov/open/license) |
| `as1_*`, `cube_*` | [kovacsv/occt-import-js](https://github.com/kovacsv/occt-import-js) test files (as1: CAx-IF) | repository is LGPL-2.1; no separate terms found for the files |
| `cadquery_colors` | [CadQuery](https://github.com/CadQuery/cadquery) test data | Apache-2.0 repository |
| `minisb`, `stealthburner`, `voron_legacy` | [VoronDesign](https://github.com/VoronDesign) | GPL-3.0 |
| `rpi4b` | [FreeCAD-library](https://github.com/FreeCAD/FreeCAD-library) | CC-BY 3.0 |
