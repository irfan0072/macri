#!/bin/bash
# Saves pictures of every screen for visual review.
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
d=$(mktemp -d "$PWD/.build/shots.XXXXXX")
swiftc -swift-version 5 -D MACRI_QA -suppress-warnings -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" Sources/Macri/*.swift scripts/Shots.swift -o "$d/shots" &
ffmpeg -loglevel error -f lavfi -i testsrc2=size=1280x720:rate=30 -f lavfi -i "sine=300" -af "volume='if(lt(mod(t,3),1.6),1,0.02)':eval=frame" -t 8 -c:v libx264 -pix_fmt yuv420p -c:a aac "$d/in.mp4"
wait $!
wait
# A hung window must not block the script.
perl -e 'alarm 90; exec @ARGV' "$d/shots" "$d" "$d/in.mp4"
echo "$d"
