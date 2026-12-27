#!/bin/bash
# Makes the pictures in assets/ again from the real app. Windows appear on screen for about a minute.
set -eu
here=$(cd "$(dirname "$0")" && pwd); cd "$here/../../.."
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"; mkdir -p .build "$here/assets"
d=$(mktemp -d "$PWD/.build/intro.XXXXXX")
swiftc -swift-version 5 -D MACRI_QA -suppress-warnings -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" Sources/Macri/*.swift "$here/capture.swift" -o "$d/capture" & build=$!
page() { "$chrome" --headless --disable-gpu --hide-scrollbars --default-background-color=00000000 --user-data-dir="$d/c$3" --force-device-scale-factor=$4 --window-size=$2 --screenshot="$d/$3.png" "file://$1" 2>/dev/null; }
page "$PWD/assets/demo.html" 1920,1080 report 2 & a=$!
page "$here/customers.html" 1920,1080 customers 2 & b=$!
page "$PWD/assets/face.svg" 1280,720 face 1 & c=$!
page "$PWD/assets/icon.svg" 1024,1024 icon 1 & e=$!
wait $a $b $c $e
ffmpeg -loglevel error -loop 1 -r 30 -i "$d/report.png" -i "$here/voice.wav" -vf scale=1920:1080 -t 12 -c:v libx264 -crf 12 -pix_fmt yuv420p -c:a aac "$d/in.mp4"
ffmpeg -loglevel error -loop 1 -r 30 -i "$d/face.png" -t 12 -c:v libx264 -pix_fmt yuv420p "$d/face.mp4"
ffmpeg -loglevel error -i "$here/voice.wav" -t 12 "$d/mic.wav"
wait $build
perl -e 'alarm 110; exec @ARGV' "$d/capture" "$d" "$d/in.mp4" "$d/face.mp4" "$d/mic.wav" "$d/report.png" "$d/icon.png"
rm -f "$d/face.png"
ls "$d"/*.png | xargs -P 6 -I{} sh -c 'cwebp -quiet -q 90 "$1" -o "$2/$(basename "$1" .png).webp"' _ {} "$here/assets"
cp assets/icon.svg assets/face.svg "$here/assets/"
echo "$d"
