#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SIGN_IDENTITY:?Set SIGN_IDENTITY to your Developer ID Application identity}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to your notarytool keychain profile name}"
[[ "$SIGN_IDENTITY" == "Developer ID Application:"* ]] || { echo "Developer ID Application identity required"; exit 1; }
bash scripts/test.sh
bash scripts/build.sh
xcrun notarytool submit dist/Macri.zip --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple dist/Macri.app
xcrun stapler validate dist/Macri.app
spctl --assess --type execute --verbose dist/Macri.app
ditto -c -k --keepParent dist/Macri.app "dist/Macri-$(uname -m)-notarized.zip"
shasum -a 256 "dist/Macri-$(uname -m)-notarized.zip" > dist/CHECKSUMS
