#!/usr/bin/env bash
# One command: build the prototype, fetch public samples, measure, test bad files.
#   OCCT_ROOT=<OCCT 8.0.1 install> bash run.sh [--quick]
# or OCCT_INCLUDE_DIR and OCCT_LIBRARY_DIR for an uninstalled build. Everything it writes goes to
# WORK (default: /tmp/stl2stp-step-viewer), never into the repository. OCCT 8.0.1 needs clang or GCC 10+.
set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd -P)
work=${WORK:-/tmp/stl2stp-step-viewer}
jobs=${JOBS:-4}
: "${OCCT_ROOT:=$here/../../../build/occt/install}"
mkdir -p "$work"
args=(-DOCCT_ROOT="$OCCT_ROOT")
[[ -z ${OCCT_INCLUDE_DIR:-} ]] || args+=(-DOCCT_INCLUDE_DIR="$OCCT_INCLUDE_DIR" -DOCCT_LIBRARY_DIR="$OCCT_LIBRARY_DIR")
cmake -S "$here" -B "$work/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER="${CC:-clang}" \
    -DCMAKE_CXX_COMPILER="${CXX:-clang++}" "${args[@]}" > "$work/configure.log" 2>&1 || { tail -30 "$work/configure.log"; exit 1; }
cmake --build "$work/build" --parallel "$jobs"
bash "$here/fetch_samples.sh" "$work/samples"
exec python3 -I "$here/measure.py" --build "$work/build" --samples "$work/samples" --out "$work/results" "$@"
