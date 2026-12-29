#!/bin/bash
# Native offscreen visual QA, using production views and isolated fixture data.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$root"
out="$root/.build/qa/preview"
mkdir -p "$out" "$root/.build/swift-cache"
sources=()
while IFS= read -r -d '' path; do
    [[ "$path" == Sources/main.swift ]] || sources+=("$path")
done < <(find Sources -type f -name '*.swift' -print0)
xcrun swiftc -parse-as-library -swift-version 5 -module-name CiFiPreview \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path "$root/.build/swift-cache" "${sources[@]}" Tools/Preview.swift \
    -o "$out/CiFiPreview"
"$out/CiFiPreview" --expect-zh -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
"$out/CiFiPreview" --expect-en -AppleLanguages '(en)' -AppleLocale en_US
printf 'Offscreen previews saved in %s\n' "$out"
