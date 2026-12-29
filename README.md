# ShotDesk 0.6

**Which take made it into the cut?** Give ShotDesk a rough cut and a folder of candidate clips. It looks for matching frames on your Mac, shows the source beside the edit, and groups uncertain stretches for review.

[Try the frame comparison in your browser](https://jennifferweslowski-design.github.io/shotdesk/) · [中文互动演示](https://jennifferweslowski-design.github.io/shotdesk/zh.html) · [Mac download and demo video](https://github.com/jennifferweslowski-design/shotdesk/releases/tag/v0.6) · [Chinese guide](使用说明.md) · [Feedback](https://github.com/jennifferweslowski-design/shotdesk/issues)

[![Interactive example with two trims of a synthetic eclipse, twelve frames apart](docs/preview.png)](https://jennifferweslowski-design.github.io/shotdesk/)

Cut B begins half a second earlier. At 24 fps, frame 22 of A lines up with frame 34 of B. Try **Align +12 frames** and drag the slider. Use **Copy frame link** to share the exact frame and alignment. The browser example uses a known offset and only the included sample frames. The native app estimates offsets from the footage.

## First run

**Apple silicon · macOS 13 or later · Simplified Chinese interface.** The preview is ad hoc signed and has no Apple notarization. macOS may block the download. You can review the source and build it locally. The browser demo needs no install.

1. For a quick look, open the app and use the top-left project menu. The bundled synthetic demos work without Python or FFmpeg.
2. Choose **载入同帧示例** to compare the two trims. Use the arrow keys to step, Space to play and the offset button to see the full clips.
3. Choose **载入疑难示例** to review three deliberately flagged windows in two groups. Click **复核** to confirm a candidate, choose another source or reject the match. The bracket keys move between groups. Save a copy with Command-S.
4. To trace your own cut, install the tools below first. Select **本地反查**, choose the edit and the source clips separately, then select **开始反查**. Save corrections first. Running a new trace replaces the previous results and manual decisions.

## Local tools

Tracing needs Python 3 with NumPy and FFmpeg. XML export also uses ffprobe. MKV previews need FFmpeg with libx264. These tools are separate from the download. For example, with Homebrew installed on Apple silicon, create a dedicated Python environment once for the app.

~~~sh
brew install python ffmpeg
VENV="$HOME/Library/Application Support/ShotDesk/venv"
python3 -m venv "$VENV"
"$VENV/bin/python3" -m pip install numpy
"$VENV/bin/python3" -E -c 'import numpy; print(numpy.__version__)'
ffmpeg -version
ffprobe -version
~~~

The app prefers that environment and falls back to /usr/bin/python3. Put FFmpeg and ffprobe in /opt/homebrew/bin or /usr/local/bin. Use short local clips with unique names. Matching and decoding use memory proportional to the footage.

## What to check

- Match times are approximate, in seconds from the start of each file. Review transitions, repeats, reframes and speed changes. Frame lock needs a suitable same-source overlap, constant speed and matching frame rates.
- The local source index can be disabled or cleared. ShotDesk checks source contents on each run and always analyzes the edit again. In one three-pair test with a 78.92 s edit and a single 206.17 s master, median trace time went from 30.57 s to 8.60 s. All six CSV outputs were byte-identical. This measures machine time on one Mac. It excludes manual review, and makes no prediction for a large bin.
- Export is a video-only Final Cut Pro 7 XML draft. Uncertain sections can retain the rough cut as a placeholder. Test imports in a new project. Premiere and Resolve imports have not been verified.
- Media stays local. Project files contain names and notes. XML and raw trace CSV can contain absolute paths. Treat indices as sensitive and keep client files, paths, logs and screenshots out of public feedback.

## Build and test

With Xcode Command Line Tools on an Apple silicon Mac, run these commands from a clean checkout. The second command needs the local tools above. Tests use the bundled sample clips and a temporary index.

~~~sh
bash build.sh
bash check.sh
bash package.sh
~~~

The source matcher comes from [BinQuery 0.4.0](https://github.com/jennifferweslowski-design/binquery/tree/01a2772c7624cff11871ac863ae362c8fa4bf07d). Its [MIT license](vendor/BinQuery-LICENSE.txt) applies to the vendored module. The demo clips were rendered from [an included procedural scene](Demo/orbit.cpp). Development used AI assistance.
