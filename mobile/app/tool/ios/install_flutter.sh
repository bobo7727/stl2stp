#!/usr/bin/env bash
# Unpack a pinned Flutter SDK release into $RUNNER_TEMP/flutter and put it on
# the PATH of the following GitHub Actions steps.
#
#   tool/ios/install_flutter.sh <archive path under releases/> <sha256>
set -euo pipefail

: "${RUNNER_TEMP:?}" "${GITHUB_PATH:?}"
archive="$1"
expected="$2"
file="$RUNNER_TEMP/${archive##*/}"

curl -fsSL --retry 3 -o "$file" "https://storage.googleapis.com/flutter_infra_release/releases/$archive"
if command -v sha256sum >/dev/null; then
  actual="$(sha256sum "$file" | cut -d' ' -f1)"
else
  actual="$(shasum -a 256 "$file" | cut -d' ' -f1)"
fi
[ "$actual" = "$expected" ] || { echo "FAIL Flutter archive SHA-256 mismatch" >&2; exit 1; }
case "$file" in
  *.zip) unzip -q "$file" -d "$RUNNER_TEMP" ;;
  *) tar -xf "$file" -C "$RUNNER_TEMP" ;;
esac
rm -f "$file"
echo "$RUNNER_TEMP/flutter/bin" >>"$GITHUB_PATH"
