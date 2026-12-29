#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
t="$(mktemp -d)"
trap 'rm -rf "$t"' EXIT
clang++ -std=c++17 -O3 orbit.cpp -o "$t/orbit"
for i in 1 2;do
  if test "$i" = 1;then arg=""; cut=A; else arg=cold;cut=B;fi
  "$t/orbit" $arg | ffmpeg -loglevel error -nostdin -f rawvideo -pix_fmt rgb24 -s 960x540 -r 24 -i - -an -pix_fmt yuv420p -c:v libx264 -threads 2 -preset veryfast -crf 15 -y "Take0$i.mp4"
  ffmpeg -loglevel error -nostdin -ss "$i" -i "Take0$i.mp4" -t 2 -c:v libx264 -threads 2 -preset veryfast -crf 16 -y "Cut$cut.mp4"
done
ffmpeg -nostdin -loglevel error -ss 0.5 -i Take01.mp4 -t 3 -c:v libx264 -threads 2 -preset veryfast -crf 16 -an -y CutC.mp4
