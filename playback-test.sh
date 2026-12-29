#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
target="$work/Probe.app"
trap 'rm -rf "$target" "$work/TestCache"; rmdir "$work"' EXIT
cp -R "镜头交接台 0.6.app" "$target"
plutil -replace CFBundleIdentifier -string local.shotdesk.probe "$target/Contents/Info.plist"
swiftc -whole-module-optimization -Onone -D PLAYBACK_CHECK -target arm64-apple-macosx13.0 -Xlinker -needed_framework -Xlinker AVKit -parse-as-library Layout.swift Review.swift Workbench.swift Engine.swift Compare.swift Timeline.swift EditPanel.swift Studio.swift Filmstrip.swift FrameSync.swift LocalMedia.swift Corrections.swift Desk.swift -o "$target/Contents/MacOS/ShotDeskReview"
codesign -s - --force --timestamp=none "$target"
SHOTDESK_TEST_CACHE="$work/TestCache" "$target/Contents/MacOS/ShotDeskReview"
