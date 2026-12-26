#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
d=$(mktemp -d "$PWD/.build/external.XXXXXX")
echo "$d"
app="$d/Macru Window Check.app"
mkdir -p "$app/Contents/MacOS"
swiftc -swift-version 5 -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" -suppress-warnings Sources/Macru/{Marks,Sound,Layers,Render,Recorder,Take}.swift scripts/External.swift -o "$app/Contents/MacOS/Macru"
swiftc -module-cache-path .build/cache scripts/Fixture.swift -o "$d/pattern"
cp Info.plist "$app/Contents/"
plutil -replace CFBundleIdentifier -string org.macru.windowcheck "$app/Contents/Info.plist"
plutil -replace CFBundleName -string "Macru Window Check" "$app/Contents/Info.plist"
codesign --force --sign - --options runtime "$app"
"$d/pattern" "$d" &
sleep 1
open -n -W "$app"
cat "$d/report"
grep -q '^PASS' "$d/report"
