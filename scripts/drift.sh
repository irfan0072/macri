#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
d=$(mktemp -d "$PWD/.build/drift.XXXXXX")
echo "$d"
swiftc -Osize -swift-version 5 -D MACRU_QA -module-cache-path .build/cache -target "$(uname -m)-apple-macos15" -suppress-warnings Sources/Macru/{Marks,Sound,Layers,Render,Recorder,Take}.swift scripts/Drift.swift -o "$d/drift"
python3 - "$d" <<'PY'
import math,wave,struct,sys
samples=bytearray(300*48000*2)
pulse=b''.join(struct.pack('<h',int(6500*math.sin(i*2*math.pi*660/48000)*min(1,i/100,(4800-i)/100))) for i in range(4800))
for t in list(range(1,300,30))+[298]:
    samples[t*96000:t*96000+len(pulse)]=pulse
with wave.open(sys.argv[1]+'/signal.wav','wb') as w:
    w.setparams((1,2,48000,0,'NONE','NONE'))
    w.writeframes(samples)
PY
/usr/bin/time -l "$d/drift" "$d"
python3 scripts/drift.py "$d"/*.mp4
