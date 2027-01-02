#!/usr/bin/env bash
# Builds the core, downloads public STEP files and measures the viewer on them, after all the
# checks that ctest runs as stl2stp.step_viewer_files, _damage and _random.
#   OCCT_ROOT=<OCCT 8.0.1 install> bash run.sh
# Everything it writes goes to WORK (default: /tmp/stl2stp-step-viewer), never into the repository.
set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
work=${WORK:-/tmp/stl2stp-step-viewer}
: "${OCCT_ROOT:=$here/../../../build/occt/install}"
mkdir -p "$work"
cmake -S "$here/../.." -B "$work/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DOCCT_ROOT="$OCCT_ROOT" \
    > "$work/configure.log" 2>&1 || { tail -30 "$work/configure.log"; exit 1; }
cmake --build "$work/build" --parallel "${JOBS:-4}" --target stl2stp-cli stl2stp-step-samples stl2stp-step-probe
bash "$here/fetch_samples.sh" "$work/samples"
exec python3 "$here/../../tests/step/check_step_viewer.py" --probe "$work/build/tests/stl2stp-step-probe" \
    --samples-tool "$work/build/tests/stl2stp-step-samples" --cli "$work/build/stl2stp-cli" \
    --work "$work/results" --public "$work/samples" "$@"
