#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
work=$(mktemp -d "$PWD/.build/source.XXXXXX")
zip -qr "$work/Macru-source.zip" LICENSE README.md QA.md .gitignore .github Package.swift Macru.entitlements Info.plist Sources scripts site/index.html -x '*.DS_Store'
mv "$work/Macru-source.zip" site/
