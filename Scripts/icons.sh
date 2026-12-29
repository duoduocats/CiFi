#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
variant="${1:-D}"
case "$variant" in A|B|C|D|E|F) ;; *) echo "Usage: Scripts/icons.sh [A|B|C|D|E|F]" >&2; exit 2 ;; esac
mkdir -p .build/icons/CiFi.iconset .build/qa Resources
swiftc -module-cache-path .build/icons/modules Tools/Icons.swift -o .build/icons/draw
.build/icons/draw "$variant"
file Resources/CiFi.icns
