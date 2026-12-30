#!/usr/bin/env bash
# Downloads public STEP samples into a directory OUTSIDE the repository.
# Origins and licences are listed in README.md.
set -euo pipefail
out=${1:?usage: fetch_samples.sh DIR}
mkdir -p "$out"
out=$(cd -- "$out" && pwd -P)
repo=$(cd -- "$(dirname -- "$0")" && git rev-parse --show-toplevel)
case "$out/" in "$repo"/*) echo "Choose a directory outside the repository" >&2; exit 1 ;; esac
get() { # name sha256 url
    mkdir -p "$out/$1"
    local file="$out/$1/$1.step"
    if [[ ! -f $file ]]; then
        curl -fsSL --retry 3 --max-time 300 -o "$file.part" "$3"
        mv -- "$file.part" "$file"
    fi
    echo "$2  $file" | sha256sum -c --quiet -
}
raw=https://raw.githubusercontent.com
oij=$raw/kovacsv/occt-import-js/41e470890ae0f9dc69ac50ffd5fc73e03576f4eb/test/testfiles
get as1_ap214 bc7964773fa00c1ddedc80b58930ae531f91cfc5f1f42d693f903b4dc88c21ca "$oij/cax-if/as1-oc-214.stp" &
get as1_ap203 be1254354f6929a08ce1c8049d4a0a2f4406da4ea283fc4247d009c81976641c "$oij/cax-if/as1_pe_203.stp" &
get cube_mm c3a7c0da333c4e3026468d5bc023557c3ba889609ab3232a7d577df5981d103d "$oij/cube-units/cube-mm.step" &
get cube_inch f52324692b57eba7684739c45c7f6ddbb7019a70c7e96bf70a6da726e70fbde1 "$oij/cube-units/cube-in.step" &
get cadquery_colors 1fd5c7d9325bcfb9863365faf84554f89e7e7a5e86760a0fc8d5db00619d9ef5 \
    "$raw/CadQuery/cadquery/5d71e5f8fefd399a12443bba4a87f6506992d7a0/tests/testdata/red_cube_blue_cylinder.step" &
get minisb d19b2896e3f22074ceb3c5a2b80cca682de1942b57017a8f0d1e833dd3be3d4f \
    "$raw/VoronDesign/Voron-0/Voron0.2r1/CAD/Bowden%20Toolhead/MiniSB_Bowden.step" &
get stealthburner afced4dad35ddf30f4a67d28e2ee8d9bef81b9459e6edcd806acb602ad2688fb \
    "$raw/VoronDesign/Voron-Stealthburner/1572a42e6df5d2f0ddf04a2145be4dc9c3693723/CAD/Stealthburner_CW2.5_Assembly.step" &
get rpi4b 82c055acbed781e623d8c32acfdec2254400104f2cfa21ddbc2ba0e8b80797da \
    "$raw/FreeCAD/FreeCAD-library/398e28462638aa1ce4d234d187b169a271d557bf/Computing/SingleBoardComputers/Raspberry/Raspberry%20Pi%204B/Raspberry%20Pi%204B.step" &
get voron_legacy 82eecfd29123ebad857255a6cb8c75d16306254f040d4896cea26f4c33243e1d \
    "$raw/VoronDesign/Voron-Legacy/f89a32d7e21395170373096b9fd7d5918b2facdd/CAD/VORON_Legacy_Assembly.step" &
get nist_zip 8fa78429e6d8d9b0d7681d223b6aa9ec98c3772185c55b1a0e3679b21c181911 \
    https://www.nist.gov/document/nist-pmi-step-files &
failed=0
for job in $(jobs -p); do wait "$job" || failed=1; done
[[ $failed == 0 ]] || { echo "Some samples could not be downloaded or have changed" >&2; exit 1; }
# Only the four NIST files that are used; names come from this script, not from the archive.
python3 -I - "$out" <<'PY'
import pathlib, sys, zipfile
out = pathlib.Path(sys.argv[1])
names = {
    "nist_ctc01_ap242": "NIST-PMI-STEP-Files/nist_ctc_01_asme1_ap242-e1.stp",
    "nist_ctc02_ap242": "NIST-PMI-STEP-Files/nist_ctc_02_asme1_ap242-e2.stp",
    "nist_ftc06_ap203": "NIST-PMI-STEP-Files/AP203 geometry only/nist_ftc_06_asme1_rd.stp",
    "nist_ftc08_tess": "NIST-PMI-STEP-Files/nist_ftc_08_asme1_ap242-e1-tg.stp",
}
with zipfile.ZipFile(out / "nist_zip" / "nist_zip.step") as archive:
    for name, member in names.items():
        target = out / name / (name + ".step")
        target.parent.mkdir(exist_ok=True)
        target.write_bytes(archive.read(member))
PY
echo "Samples ready in $out"
