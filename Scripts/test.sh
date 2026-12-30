#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/qa .build/swift-cache
xcrun swiftc -parse-as-library -D TESTING -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path .build/swift-cache \
    Sources/Core/*.swift Sources/Provider/*.swift Sources/Updates/*.swift Sources/Alerts.swift Sources/AppModel.swift Sources/UI/StatusImage.swift Tests/*.swift -o .build/qa/tests
.build/qa/tests
