#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SIGN_IDENTITY:?Set SIGN_IDENTITY to your Developer ID Application identity}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to your notarytool keychain profile name}"
[[ "$SIGN_IDENTITY" == "Developer ID Application:"* ]] || { echo "Developer ID Application identity required"; exit 1; }
bash scripts/test.sh
bash scripts/build.sh
xcrun notarytool submit dist/Macru.zip --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple dist/Macru.app
xcrun stapler validate dist/Macru.app
spctl --assess --type execute --verbose dist/Macru.app
ditto -c -k --keepParent dist/Macru.app "dist/Macru-$(uname -m)-notarized.zip"
shasum -a 256 "dist/Macru-$(uname -m)-notarized.zip" > dist/CHECKSUMS
