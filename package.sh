#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
name="镜头交接台 0.6"
archive="ShotDesk-0.6-macOS-arm64.zip"
trap 'rm -rf "$work"' EXIT
mkdir "$work/$name"
ditto "$name.app" "$work/$name/$name.app"
cp 使用说明.md README.md "$work/$name/"
python3 -B - "$work/$name" "$work/$archive" <<'PACK'
from pathlib import Path
import sys,zipfile
base=Path(sys.argv[1])
with zipfile.ZipFile(sys.argv[2],"w",compression=zipfile.ZIP_DEFLATED) as out:
    for f in sorted(base.rglob("*")):
        if f.is_file():out.write(f,f.relative_to(base.parent))
PACK
ditto -x -k "$work/$archive" "$work/unpacked"
copy="$work/unpacked/$name/$name.app"
test -x "$copy/Contents/MacOS/ShotDeskReview"
codesign --verify --strict "$copy"
cmp "$copy/Contents/MacOS/ShotDeskReview" "$name.app/Contents/MacOS/ShotDeskReview"
for file in Demo/*.mp4;do cmp "$file" "$copy/Contents/Resources/$(basename "$file")";done
python3 -B - "$work/$archive" <<'PY'
import sys, zipfile
z=zipfile.ZipFile(sys.argv[1])
assert z.testzip() is None
expected={'Info.plist','MacOS/ShotDeskReview','_CodeSignature/CodeResources'}
expected.update('Resources/'+n for n in 'ShotDesk.icns CutA.mp4 CutB.mp4 CutC.mp4 Take01.mp4 Take02.mp4 Example.json IssueDemo.json FrameDemo.json lookup.py timeline_xml.py binquery_engine.py BinQuery-LICENSE.txt'.split())
prefix='镜头交接台 0.6/镜头交接台 0.6.app/Contents/'
assert {n for n in z.namelist() if not n.endswith('/')}=={prefix+n for n in expected}|{'镜头交接台 0.6/使用说明.md','镜头交接台 0.6/README.md'}
for path in z.namelist():
    if path.endswith(('.json','.md','.py','.plist')):
        assert b'/Users/' not in z.read(path)
print('PASS · bundle allowlist and privacy checks')
PY
mv "$work/$archive" "$archive"
ls -lh "$archive"
