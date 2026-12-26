#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/Macri.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build
work=$(mktemp -d "$PWD/.build/release.XXXXXX")
slices=()
for arch in ${MACRI_ARCHS:-arm64 x86_64}; do
  case "$arch" in arm64|x86_64) ;; *) echo "Unknown CPU $arch"; exit 1;; esac
  (swiftc -module-cache-path ".build/cache-$arch" -suppress-warnings -swift-version 5 -target "$arch-apple-macos15" -Osize -whole-module-optimization Sources/Macri/*.swift -o "$work/$arch"
  strip -x "$work/$arch") &
  slices+=("$work/$arch")
done
for job in $(jobs -p); do wait "$job"; done
lipo -create "${slices[@]}" -output "$work/Macri"
mv "$work/Macri" "$app/Contents/MacOS/Macri"
swift -module-cache-path .build/cache scripts/Icon.swift
cp Info.plist "$app/Contents/"
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime --entitlements Macri.entitlements "$app"
codesign --verify --all-architectures --strict "$app"
lipo -archs "$app/Contents/MacOS/Macri"
ditto -c -k --keepParent "$app" "$work/Macri.zip"
mv "$work/Macri.zip" dist/Macri.zip
du -sh "$app" dist/Macri.zip
