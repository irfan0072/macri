#!/bin/bash
# Makes the README pictures in assets/readme. Run scripts/pictures.sh first if the interface changed.
# Needs Chrome, FFmpeg, img2webp and cwebp.
set -eu
cd "$(dirname "$0")/.."
chrome=${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}
mkdir -p .build assets/readme
d=$(mktemp -d "$PWD/.build/readme.XXXXXX")
swiftc -swift-version 5 -D MACRI_QA -suppress-warnings -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" Sources/Macri/*.swift scripts/Demo.swift -o "$d/demo" &
build=$!
# page NAME WIDTH HEIGHT: a transparent picture at double size
page() {
  "$chrome" --headless --disable-gpu --hide-scrollbars --allow-file-access-from-files --user-data-dir="$d/chrome-$1" --force-device-scale-factor=2 \
    --default-background-color=00000000 --window-size="$2,$3" --screenshot="$d/$1.png" "file://$PWD/assets/readme.html#$1" 2>/dev/null
  cwebp -quiet -q 86 "$d/$1.png" -o "assets/readme/$1.webp"
}
still() { "$chrome" --headless --disable-gpu --hide-scrollbars --user-data-dir="$d/chrome-$1" --window-size="$3" --screenshot="$d/$1.png" "file://$PWD/assets/$2" 2>/dev/null; }
still screen demo.html 1920,1080 & a=$!
still face face.svg 1280,720 & b=$!
wait $a $b
ffmpeg -loglevel error -loop 1 -r 30 -i "$d/screen.png" -t 8 -c:v libx264 -crf 12 -pix_fmt yuv420p "$d/in.mp4"
ffmpeg -loglevel error -loop 1 -r 30 -i "$d/face.png" -t 8 -c:v libx264 -pix_fmt yuv420p "$d/face.mp4"
wait $build
perl -e 'alarm 100; exec @ARGV' "$d/demo" "$d" "$d/in.mp4" "$d/face.mp4"
cp "$d/drawn.png" .build/drawn.png
img2webp -loop 0 -lossy -q 72 -m 4 -d 50 "$d"/f[0-9]*.png -o assets/readme/demo.webp >/dev/null & jobs=$!
page hero 1280 860 & jobs="$jobs $!"
page recorder 1280 300 & jobs="$jobs $!"
for n in drawn polish library setup; do page $n 800 500 & jobs="$jobs $!"; done
for j in $jobs; do wait "$j"; done
du -h assets/readme/*
echo "$d"
