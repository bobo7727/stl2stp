# Estimate calibration

`calib.py` / `calib2.py` generate test meshes (UV spheres = curved, tessellated
boxes = planar), run `stl2stp-cli convert` and record wall time and output size.
Results from the dev PC (WSL2 Ubuntu 20.04, gcc-10, OCCT 8.0.1, output on /mnt/d),
2026-10-21, second (idle-machine) session with closed meshes: `calib.csv`
(`solids` = solids written; all 1), `calib2.csv`. The first session's numbers
(busier machine, spheres still open) are kept as `busyRows` in the test. Coefficients fitted from them live in
`lib/core/estimate.dart` (`Coefficients.calibrated`); sizes come from `sizes.csv`
(2026-12-23, bytes only: STEP files lost their redundant pcurves, so the `bytes`
columns of the older CSVs are out of date); `test/core_test.dart`
checks every measurement falls inside the predicted range.

    python3 calib.py  <path/to/stl2stp-cli> <out-dir> [mesh,...]   # ~15 min, one conversion at a time; optional mesh-name filter
    python3 calib2.py <path/to/stl2stp-cli> <out-dir>   # simplification, ~2 min

Notes: `convert` already includes the STEP read-back verification
(`readback_ms` in its log); the `readback` column in calib.csv is an extra
separate `stl2stp-cli readback` run. Some `tess_box` faces are wound inwards (the
core re-orients them and warns "triangle(s) re-oriented"); spheres are
closed with exact single-vertex poles (before 2026-10-21 the south pole was 64 points
~1e-15 apart, i.e. an open mesh). Meshes and outputs are deleted after each run.
To calibrate a phone, time a few conversions in the app and set
`Estimator(deviceFactor: phone/PC)`.
