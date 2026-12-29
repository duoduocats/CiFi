#!/bin/bash
# Prepare local artifacts only. Publishing to GitHub is a separate, explicit step.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${BUILD_DIR:-$PWD/.build/product}"
mkdir -p "$out"
export BUILD_DIR="$(cd "$out" && pwd -P)"
version="$(plutil -extract CiFiReleaseVersion raw Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[1-9][0-9]*)?$ ]]
[[ "${version%%-*}" == "$(plutil -extract CFBundleShortVersionString raw Info.plist)" ]]
[[ "$(plutil -extract CiFiUpdateHealthProtocol raw Info.plist)" == 1 ]]
if [[ "${1:-}" != "--built" ]]; then
    bash Scripts/build.sh
fi
cmp Info.plist "$BUILD_DIR/CiFi.app/Contents/Info.plist"
bash Scripts/dmg.sh
file="CiFi-$version-universal.dmg"
cp "$BUILD_DIR/CiFi.dmg" "$BUILD_DIR/$file"
bash Scripts/sign-update.sh sign "$BUILD_DIR/$file"
(cd "$BUILD_DIR" && shasum -a 256 -c "$file.sha256")
printf 'Prepared v%s in %s\n%s\n%s.sha256\n%s.sig\n' "$version" "$BUILD_DIR" "$file" "$file" "$file"
