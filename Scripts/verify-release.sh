#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
prev="${1:?Supply a path to a previous CiFi.app bundle}"
mkdir -p .build/qa .build/swift-cache
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
  -module-cache-path .build/swift-cache Sources/Updates/{UpdateRelease,UpdateInstaller,UpdateHealth}.swift \
  Tests/Installer/VerifyRelease.swift -o .build/qa/verify-release
.build/qa/verify-release "${BUILD_DIR:-$PWD/.build/product}" "$prev"
