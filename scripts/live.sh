#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
d=$(mktemp -d "$PWD/.build/live.XXXXXX")
echo "$d"
swiftc -D MACRI_QA -suppress-warnings -Osize -swift-version 5 -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" Sources/Macri/*.swift scripts/Live.swift -o "$d/live"
for fps in ${MACRI_TEST_MODES:-30 60 pause}; do
  mkdir "$d/$fps"
  /usr/bin/time -l "$d/live" "$fps" "$d/$fps"
  if [ "$fps" = faults ]; then continue; fi
  for movie in "$d/$fps"/*.mp4; do ffprobe -v error -show_entries stream=width,height,avg_frame_rate,nb_frames,duration -of compact "$movie"; done
done
