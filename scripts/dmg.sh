#!/bin/bash
# Packs dist/Macri.app into dist/Macri.dmg. Run scripts/build.sh first. The app is not changed.
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/Macri.app
codesign --verify --all-architectures --strict "$app"
mkdir -p .build
work=$(mktemp -d "$PWD/.build/dmg.XXXXXX")
mkdir -p "$work/files/.background" "$work/volume"
ditto "$app" "$work/files/Macri.app"
ln -s /Applications "$work/files/Applications"
cp assets/dmg.png "$work/files/.background/window.png"
cp "$app/Contents/Resources/"*.icns "$work/files/.VolumeIcon.icns"
hdiutil create -quiet -volname Macri -srcfolder "$work/files" -fs HFS+ -format UDRW -size 40m "$work/draft.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$work/volume" "$work/draft.dmg"
trap 'hdiutil detach -quiet -force "$work/volume" 2>/dev/null || true' EXIT
python3 scripts/dmg.py "$work/volume"
xcrun SetFile -a C "$work/volume"
for try in 1 2 3 4 5; do hdiutil detach -quiet "$work/volume" && break; sleep 1; done
trap - EXIT
hdiutil convert -quiet "$work/draft.dmg" -format ULMO -o "$work/Macri.dmg"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then codesign --sign "$SIGN_IDENTITY" "$work/Macri.dmg"; fi
hdiutil verify -quiet "$work/Macri.dmg"
mv "$work/Macri.dmg" dist/Macri.dmg
(cd dist && shasum -a 256 Macri.dmg Macri.zip > CHECKSUMS)
du -h dist/Macri.dmg
