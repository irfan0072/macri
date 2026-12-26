#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
d=$(mktemp -d "$PWD/.build/test.XXXXXX")
echo "$d"
ffmpeg -loglevel error -f lavfi -i testsrc2=size=640x360:rate=30 -f lavfi -i sine=frequency=400 -t 3 -c:v libx264 -c:a aac "$d/in.mp4"
ffmpeg -loglevel error -display_rotation:v:0 90 -i "$d/in.mp4" -an -c copy "$d/rotate.mp4"
swiftc -swift-version 5 -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" -suppress-warnings Sources/Macri/{Marks,Sound,Editor,Render,Recorder,Take,Layers,Subtitles}.swift scripts/Smoke.swift -o "$d/test"
/usr/bin/time -l "$d/test" "$d/in.mp4" "$d/out.mp4" "$@"
