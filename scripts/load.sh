#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
d=$(mktemp -d "$PWD/.build/load.XXXXXX")
swiftc -suppress-warnings -O -swift-version 5 -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" Sources/Macri/{Marks,Sound,Layers,Render,Recorder,Take}.swift scripts/Load.swift -o "$d/load"
/usr/bin/time -l "$d/load"
