#!/bin/bash
# Maintainer tool. Neither the private key nor this executable ships in CiFi.app.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
umask 077
mkdir -p "$root/.build/swift-cache"
work="$(mktemp -d "$root/.build/sign-update.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
/usr/bin/xcrun swiftc -parse-as-library -swift-version 5 -Osize \
  -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$root/.build/swift-cache" \
  "$root/Tools/SignUpdate.swift" -o "$work/CiFiSigner"
"$work/CiFiSigner" "$root/Info.plist" "$@"
