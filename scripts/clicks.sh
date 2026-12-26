#!/bin/bash
# Opens a test window for a few seconds and checks clicks, drags and keys.
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
d=$(mktemp -d "$PWD/.build/clicks.XXXXXX")
echo "$d"
swiftc -swift-version 5 -D MACRI_QA -suppress-warnings -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" Sources/Macri/*.swift scripts/Clicks.swift -o "$d/clicks" &
ffmpeg -loglevel error -f lavfi -i testsrc2=size=1280x720:rate=30 -f lavfi -i "sine=300" -t 8 -c:v libx264 -pix_fmt yuv420p -c:a aac -af volume=0.01 "$d/in.mp4"
wait $!
wait
perl -e 'alarm 60; exec @ARGV' "$d/clicks" "$d" "$d/in.mp4"
