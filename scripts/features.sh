#!/bin/bash
# Builds once, then runs four independent feature suites side by side.
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
d=$(mktemp -d "$PWD/.build/features.XXXXXX")
echo "$d"
swiftc -swift-version 5 -D MACRI_QA -suppress-warnings -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" Sources/Macri/*.swift scripts/Features.swift -o "$d/test" &
build=$!
make() { ffmpeg -loglevel error -y "$@"; }
mkdir "$d/media"
m="$d/media"
x="-c:v libx264 -pix_fmt yuv420p -colorspace bt709 -color_primaries bt709 -color_trc bt709"
make -f lavfi -i "color=0x808080:s=1280x720:r=30" -t 6 $x "$m/flat.mp4"
make -f lavfi -i "color=red:s=640x360:r=30" -f lavfi -i "color=lime:s=640x360:r=30" -f lavfi -i "color=blue:s=640x360:r=30" -f lavfi -i "color=white:s=640x360:r=30" -filter_complex "[0][1]hstack[a];[2][3]hstack[b];[a][b]vstack" -t 6 $x "$m/quad.mp4"
make -f lavfi -i "color=black:s=1280x720:r=30" -vf "geq=lum='if(mod(floor(X/4),2),235,16)':cb=128:cr=128" -t 6 $x "$m/fine.mp4"
make -f lavfi -i "color=0x336699:s=640x360:r=3" -t 6 $x "$m/slow.mp4"
make -f lavfi -i "color=gray:s=320x180:r=30" -f lavfi -i "sine=300:r=48000" -af "volume='if(between(t,0,1)+between(t,3,4),1,0)':eval=frame" -t 6 $x -c:a aac "$m/talk.mp4"
make -f lavfi -i "sine=440:r=48000" -t 5 -c:a aac "$m/tone.m4a"
say -v Samantha -r 170 -o "$d/say.aiff" "Welcome to the screen recorder. [[slnc 900]] This part checks the voice cleanup. [[slnc 1100]] Timing must stay the same."
make -i "$d/say.aiff" -f lavfi -i "anoisesrc=a=0.02:c=pink:r=48000" -filter_complex "[0]aresample=48000[v];[v][1]amix=inputs=2:duration=first:normalize=0" -ac 1 -c:a aac "$m/voice.m4a"
wait $build
pids=()
for part in ${MACRI_PARTS:-model render audio editor}; do
  cp -R "$m" "$d/$part"
  "$d/test" "$d/$part" "$part" > "$d/$part.log" 2>&1 &
  pids+=($!)
done
status=0
for pid in "${pids[@]}"; do wait "$pid" || status=1; done
grep -hE '^(PASS|FAIL)|rror' "$d"/*.log
exit $status
