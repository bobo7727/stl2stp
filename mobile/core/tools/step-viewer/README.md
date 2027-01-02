# Measuring the STEP viewer on public files

`ctest` runs `stl2stp.step_viewer_files`, `_damage` and `_random` on files it makes itself. This directory adds real files, up to
69 MB, that are downloaded with fixed checksums and never stored in the repository:

```bash
OCCT_ROOT=/path/to/occt-8.0.1 bash run.sh
```

The table goes to `$WORK/results/results.md` (default `WORK`: `/tmp/stl2stp-step-viewer`). OCCT 8.0.1 needs
clang 10 or GCC 10; choose them with `CC` and `CXX`. The first run takes minutes longer, because it exports a
50,000-face STEP file. One file: `build/tests/stl2stp-step-probe [--tree] [--ply out.ply] file.step`.

How the reader works: OCCT repairs every body on one thread while reading, which is most of the loading time.
Here bodies are read unrepaired, split into independent pieces, then repaired and meshed on several threads
(`src/step_scene.cpp`). Solids made only of flat triangles, such as our own exports, are taken over directly.
Because OCCT follows missing references in damaged files and crashes, `src/step_check.cpp` checks the parsed
model first: damaged faces are left out and counted, damaged structure is refused.

| Sample | Origin | Terms |
|---|---|---|
| `nist_*` | [NIST MBE PMI test files](https://www.nist.gov/document/nist-pmi-step-files) | [NIST licence](https://www.nist.gov/open/license) |
| `as1_*`, `cube_*` | [kovacsv/occt-import-js](https://github.com/kovacsv/occt-import-js) test files (as1: CAx-IF) | repository is LGPL-2.1; no separate terms found for the files |
| `cadquery_colors` | [CadQuery](https://github.com/CadQuery/cadquery) test data | Apache-2.0 |
| `minisb`, `stealthburner`, `voron_legacy` | [VoronDesign](https://github.com/VoronDesign) | GPL-3.0 |
| `rpi4b` | [FreeCAD-library](https://github.com/FreeCAD/FreeCAD-library) | CC-BY 3.0 |
