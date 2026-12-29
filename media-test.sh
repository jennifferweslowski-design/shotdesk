#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
d="$(mktemp -d)"
trap 'rm -f "$d/test"; rmdir "$d"' EXIT
swiftc -target arm64-apple-macosx13.0 -parse-as-library Layout.swift Review.swift Engine.swift Studio.swift Workbench.swift LocalMedia.swift media-test.swift -o "$d/test"
"$d/test"
