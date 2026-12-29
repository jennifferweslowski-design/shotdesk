#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="镜头交接台 0.6.app/Contents"
if [ -e "$app" ]; then
  echo "Move the existing build out of the repository before rebuilding." >&2
  exit 1
fi
mkdir -p "$app/MacOS" "$app/Resources"
if [[ ! -s "$app/Resources/ShotDesk.icns" || makeicon.swift -nt "$app/Resources/ShotDesk.icns" ]]; then
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
icons="$work/ShotDesk.iconset"
mkdir "$icons"
swift makeicon.swift "$icons"
iconutil --convert icns "$icons" --output "$app/Resources/ShotDesk.icns"
fi
cp IssueDemo.json FrameDemo.json Example.json lookup.py timeline_xml.py Demo/{CutA,CutB,CutC,Take01,Take02}.mp4 "$app/Resources/"
cp vendor/binquery_engine.py "$app/Resources/binquery_engine.py"
cp vendor/BinQuery-LICENSE.txt "$app/Resources/BinQuery-LICENSE.txt"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIconFile</key><string>ShotDesk.icns</string>
<key>CFBundleName</key><string>镜头交接台</string>
<key>CFBundleIdentifier</key><string>local.shotdesk.trace06</string>
<key>CFBundleExecutable</key><string>ShotDeskReview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.6</string>
<key>CFBundleVersion</key><string>60</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PLIST
plutil -lint "$app/Info.plist"
swiftc -whole-module-optimization -Onone -target arm64-apple-macosx13.0 -Xlinker -needed_framework -Xlinker AVKit -parse-as-library Layout.swift Review.swift Workbench.swift Engine.swift Compare.swift Timeline.swift EditPanel.swift Studio.swift Filmstrip.swift FrameSync.swift LocalMedia.swift Corrections.swift Desk.swift -o "$app/MacOS/ShotDeskReview"
codesign -s - --force --timestamp=none "镜头交接台 0.6.app"
codesign --verify --strict "镜头交接台 0.6.app"
