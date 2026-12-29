#!/bin/bash
# Offline build with the Apple SDK. No provisioning profile or external libraries.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
out="${BUILD_DIR:-$root/.build/product}"
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"
cd "$root"
archs=(arm64 x86_64)
flags=(-Osize -whole-module-optimization)
case "${1:-}" in
    --native) archs=("$(uname -m)"); flags=(-Onone -D DEBUG) ;;
    "") ;;
    *) echo "Usage: Scripts/build.sh [--native]" >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || { echo "Unexpected build arguments" >&2; exit 2; }
[[ -f Sources/main.swift ]] || { echo "Missing Sources/main.swift" >&2; exit 1; }
[[ -s Resources/CiFi.icns ]] || { echo "Run Scripts/icons.sh to generate CiFi.icns" >&2; exit 1; }
plutil -lint Info.plist
sources=()
while IFS= read -r -d '' path; do
    sources+=("$path")
done < <(find Sources -type f -name '*.swift' -print0)

work="$(mktemp -d "$out/.build-CiFi.XXXXXX")"
cleanup() {
    if [[ -d "$work/previous.app" && ! -e "$out/CiFi.app" ]]; then
        mv "$work/previous.app" "$out/CiFi.app"
    fi
    rm -rf "$work"
}
trap cleanup EXIT
app="$work/CiFi.app"
bin="$app/Contents/MacOS/CiFi"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res"/{en,zh-Hans}.lproj "$root/.build/swift-cache"
cp Info.plist "$app/Contents/"
cp Resources/CiFi.icns "$res/"
printf '"NSLocalNetworkUsageDescription" = "%s";\n' "$(plutil -extract NSLocalNetworkUsageDescription raw Info.plist)" > "$res/en.lproj/InfoPlist.strings"
printf '%s\n' '"NSLocalNetworkUsageDescription" = "CiFi 通过本地网络连接你的随身 Wi-Fi，显示蜂窝信号、电量和流量，并管理设备。";' > "$res/zh-Hans.lproj/InfoPlist.strings"
plutil -lint "$res/"*.lproj/InfoPlist.strings

sdk="$(xcrun --sdk macosx --show-sdk-path)"
slices=()
for arch in "${archs[@]}"; do
    slice="$work/CiFi-$arch"
    echo "Building CiFi for $arch"
    xcrun swiftc -swift-version 5 -module-name CiFi -sdk "$sdk" \
        -target "$arch-apple-macosx14.0" -module-cache-path "$root/.build/swift-cache" \
        "${flags[@]}" "${sources[@]}" -o "$slice"
    if [[ $# -eq 0 ]]; then
        xcrun strip -x "$slice"
    fi
    slices+=("$slice")
done
if [[ ${#slices[@]} -eq 1 ]]; then
    mv "${slices[0]}" "$bin"
else
    xcrun lipo -create "${slices[@]}" -output "$bin"
fi
xcrun lipo "$bin" -verify_arch "${archs[@]}"
for arch in "${archs[@]}"; do
    xcrun otool -arch "$arch" -l "$bin" | awk '$1=="minos" && $2=="14.0" { ok=1 } END { exit !ok }'
done
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --deep --all-architectures "$app"
[[ -x "$bin" ]]
bytes="$(find "$app" -type f -exec stat -f %z {} + | awk '{n+=$1} END {print n}')"
if [[ -e "$out/CiFi.app" || -L "$out/CiFi.app" ]]; then
    prior="$out/CiFi.app"
    [[ ! -L "$prior" && "$(plutil -extract CFBundleIdentifier raw "$prior/Contents/Info.plist")" = com.duoduocat.cifi ]] || {
        echo "Refusing to replace an unrelated app" >&2; exit 1;
    }
    mv "$prior" "$work/previous.app"
fi
mv "$app" "$out/CiFi.app"
printf 'Built %s/CiFi.app (%s bytes, %s)\n' "$out" "$bytes" "${archs[*]}"
