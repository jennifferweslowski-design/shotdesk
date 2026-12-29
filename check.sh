#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
python=/usr/bin/python3
local_python="$HOME/Library/Application Support/ShotDesk/venv/bin/python3"
if test -x "$local_python"; then python="$local_python"; fi
"$python" -E -B -c 'import numpy;print(numpy.__version__)'
codesign --verify --strict "镜头交接台 0.6.app"
"$python" -B cache-test.py
bash media-test.sh
bash playback-test.sh
