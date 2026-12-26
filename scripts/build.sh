#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/Macru.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build
work=$(mktemp -d "$PWD/.build/release.XXXXXX")
slices=()
for arch in ${MACRU_ARCHS:-arm64 x86_64}; do
  case "$arch" in arm64|x86_64) ;; *) echo "Unknown CPU $arch"; exit 1;; esac
  (swiftc -module-cache-path ".build/cache-$arch" -suppress-warnings -swift-version 5 -target "$arch-apple-macos15" -Osize -whole-module-optimization Sources/Macru/*.swift -o "$work/$arch"
  strip -x "$work/$arch") &
  slices+=("$work/$arch")
done
for job in $(jobs -p); do wait "$job"; done
lipo -create "${slices[@]}" -output "$work/Macru"
mv "$work/Macru" "$app/Contents/MacOS/Macru"
swift -module-cache-path .build/cache scripts/Icon.swift
cp Info.plist "$app/Contents/"
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime --entitlements Macru.entitlements "$app"
codesign --verify --all-architectures --strict "$app"
lipo -archs "$app/Contents/MacOS/Macru"
ditto -c -k --keepParent "$app" "$work/Macru.zip"
mv "$work/Macru.zip" dist/Macru.zip
du -sh "$app" dist/Macru.zip
