#!/bin/bash
# Makes review material for one rendered reel: a 40-frame contact sheet, key frames and a
# small mp4. Usage: ci/previews.sh <reel.mp4> <output dir>
set -u
f="$1"
out="$2"
name=$(basename "$f" .mp4)
mkdir -p "$out"
dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$f")
rate=$(python3 -c "print(max(0.5, round(40 / max(float('$dur'), 1), 3)))")
ffmpeg -v error -y -i "$f" -vf "fps=$rate,scale=180:-1,tile=10x4:padding=4" -frames:v 1 "$out/${name}_sheet.jpg"
for t in 0.5 1.5 2.5 3.5 5 7; do
  ffmpeg -v error -y -ss "$t" -i "$f" -frames:v 1 -vf scale=540:-1 "$out/${name}_t${t}.jpg" || true
done
ffmpeg -v error -y -i "$f" -vf scale=360:-2 -c:v libx264 -crf 26 -preset veryfast "$out/${name}_small.mp4"
# A 720p copy good enough to judge quality on a phone screen.
ffmpeg -v error -y -i "$f" -vf scale=720:-2 -c:v libx264 -crf 21 -preset veryfast -movflags +faststart "$out/${name}_720.mp4"
