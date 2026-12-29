#!/bin/bash
# Package only the verified universal release, never a native-only development build.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
out="${BUILD_DIR:-$root/.build/product}"
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"
app="$out/CiFi.app"
if [[ ! -d "$app" ]]; then
    BUILD_DIR="$out" "$root/Scripts/build.sh"
fi
[[ ! -L "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = com.duoduocat.cifi ]]
codesign --verify --strict --deep --all-architectures "$app"
xcrun lipo "$app/Contents/MacOS/CiFi" -verify_arch arm64 x86_64 || {
    echo "Run Scripts/build.sh without --native first." >&2
    exit 1
}
work="$(mktemp -d "$out/.package-CiFi.XXXXXX")"
mounted=false
cleanup() {
    if $mounted; then
        hdiutil detach "$work/volume" -quiet || return
    fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/stage" "$work/volume"
ditto "$app" "$work/stage/CiFi.app"
ln -s /Applications "$work/stage/Applications"
cp "$app/Contents/Resources/CiFi.icns" "$work/stage/.VolumeIcon.icns"
hdiutil create -quiet -volname CiFi -fs HFS+ -format UDRW -srcfolder "$work/stage" "$work/edit.dmg"
hdiutil attach -quiet -noautoopen -nobrowse -mountpoint "$work/volume" "$work/edit.dmg"
mounted=true
if tool="$(xcrun --find SetFile 2>/dev/null)"; then
    "$tool" -a C "$work/volume"
fi
hdiutil detach -quiet "$work/volume"
mounted=false
hdiutil convert -quiet "$work/edit.dmg" -format UDZO -imagekey zlib-level=9 -o "$work/CiFi.dmg"
hdiutil verify "$work/CiFi.dmg" -quiet
hdiutil attach -quiet -readonly -noautoopen -nobrowse -mountpoint "$work/volume" "$work/CiFi.dmg"
mounted=true
[[ "$(readlink "$work/volume/Applications")" = /Applications ]]
codesign --verify --strict --deep --all-architectures "$work/volume/CiFi.app"
cmp "$work/volume/CiFi.app/Contents/MacOS/CiFi" "$app/Contents/MacOS/CiFi"
hdiutil detach -quiet "$work/volume"
mounted=false
mv -f "$work/CiFi.dmg" "$out/CiFi.dmg"
shasum -a 256 "$out/CiFi.dmg"
