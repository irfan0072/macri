#!/bin/bash
# Makes the product pictures for the website and README. Needs Chrome, FFmpeg and cwebp.
set -eu
cd "$(dirname "$0")/.."
chrome=${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}
mkdir -p .build web/static
d=$(mktemp -d "$PWD/.build/pictures.XXXXXX")
swiftc -swift-version 5 -D MACRI_QA -suppress-warnings -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" Sources/Macri/*.swift scripts/Shots.swift -o "$d/shots" &
build=$!
page() { "$chrome" --headless --disable-gpu --hide-scrollbars --user-data-dir="$d/chrome" --window-size="$3" --screenshot="$2" "file://$PWD/$1" 2>/dev/null; }
page assets/demo.html "$d/demo.png" 1920,1080
page assets/face.svg "$d/face.png" 1280,720
page assets/social.html "$d/social.png" 1200,630
ffmpeg -loglevel error -loop 1 -r 30 -i "$d/demo.png" -f lavfi -i "sine=300" -af "volume='if(lt(mod(t,3),1.6),1,0.05)':eval=frame" -t 8 -c:v libx264 -pix_fmt yuv420p -c:a aac "$d/in.mp4"
ffmpeg -loglevel error -loop 1 -r 30 -i "$d/face.png" -t 8 -c:v libx264 -pix_fmt yuv420p "$d/face.mp4"
wait $build
perl -e 'alarm 60; exec @ARGV' "$d/shots" "$d" "$d/in.mp4" "$d/face.mp4"
for n in editor library recorder setup draw; do
  cwebp -quiet -q 84 "$d/$n.png" -o "web/static/$n.webp"
  cwebp -quiet -q 80 -resize 1000 0 "$d/$n.png" -o "web/static/$n-small.webp"
done
cp "$d/social.png" web/static/social.png
"$chrome" --headless --disable-gpu --hide-scrollbars --user-data-dir="$d/chrome" --force-device-scale-factor=2 --window-size=660,500 --screenshot="$PWD/assets/dmg.png" "file://$PWD/assets/dmg.html" 2>/dev/null
sips -s dpiWidth 144 -s dpiHeight 144 assets/dmg.png >/dev/null
echo "$d"
