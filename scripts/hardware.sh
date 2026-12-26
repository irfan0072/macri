#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
d=$(mktemp -d "$PWD/.build/hardware.XXXXXX")
echo "$d"
app="$d/Macri QA.app"
mkdir -p "$app/Contents/MacOS"
swiftc -swift-version 5 -D MACRI_QA -suppress-warnings -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" Sources/Macri/{Marks,Sound,Layers,Render,Recorder,Take,Subtitles,Editor}.swift scripts/Hardware.swift -o "$app/Contents/MacOS/Macri"
cp Info.plist "$app/Contents/"
plutil -replace CFBundleIdentifier -string org.macri.hardwareqa "$app/Contents/Info.plist"
plutil -replace CFBundleName -string "Macri QA" "$app/Contents/Info.plist"
codesign --force --sign - --options runtime --entitlements Macri.entitlements "$app"
say -v Samantha -r 160 -o "$d/reference.aiff" "Camera and microphone. This is a screen recording test."
open -n -W "$app" --args "$@"
cat "$d/results.txt"
echo
grep -q "Finished. Temporary media removed." "$d/results.txt"
if grep -Eiq 'failure:|error:|warning:|granted = false|cleanup failed' "$d/results.txt"; then exit 1; fi
for mode in "$@"; do
  case "$mode" in
    --devices|--combined) grep -q "Decoded webcam" "$d/results.txt" ;;
    --sound) grep -q "Audio streams 1" "$d/results.txt" ;;
    --speech) grep -q "Recognized 5/5" "$d/results.txt" ;;
  esac
done
if grep -q 'Transcribing test audio' "$d/results.txt"; then
  grep -q 'Combined export duration' "$d/results.txt"
  grep -q 'Segment 1 identified 5/5' "$d/results.txt"
  if grep -q 'Recording after resume' "$d/results.txt"; then
    grep -q 'Segment 2 identified 5/5' "$d/results.txt"
  fi
fi
