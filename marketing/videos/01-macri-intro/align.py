"""Matches the words heard in voice.wav (heard.json) with the script. Writes timing.json and captions.srt."""
import difflib, json, re
from pathlib import Path
here = Path(__file__).parent
heard = json.loads((here / "heard.json").read_text())
norm = lambda s: re.sub(r"[^a-z0-9]", "", s.lower())
flat = []  # (scene, line, index in line, caption word)
script = json.loads((here / "script.json").read_text())
for s in script["scenes"]:
    for n, l in enumerate(s["lines"]):
        for i, w in enumerate(l["caption"].split()):
            flat.append([s["id"], n, i, w, None, None])
a, b = [norm(f[3]) for f in flat], [norm(h[0]) for h in heard]
for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes():
    if tag == "equal":
        for k in range(i2 - i1):
            flat[i1 + k][4:] = heard[j1 + k][1:]
    elif i2 > i1:  # different spelling: share the time that was heard
        t0 = heard[j1][1] if j1 < len(heard) else heard[-1][2]
        t1 = heard[j2 - 1][2] if j2 > j1 else t0
        for k in range(i2 - i1):
            flat[i1 + k][4:] = [t0 + (t1 - t0) * k / (i2 - i1), t0 + (t1 - t0) * (k + 1) / (i2 - i1)]
        print("spelling:", [f[3] for f in flat[i1:i2]], "heard", [h[0] for h in heard[j1:j2]], round(t0, 2))
json.dump([dict(scene=f[0], line=f[1], w=f[3], a=round(f[4], 2), b=round(f[5], 2)) for f in flat], open(here / "timing.json", "w"))
# The same words, and the shape of the voice, for index.html.
import wave, numpy as np
with wave.open(str(here / "voice.wav")) as v:
    x = np.frombuffer(v.readframes(v.getnframes()), np.int16) / 32768
    n = v.getframerate() // 20
peaks = [round(float(np.abs(x[i:i + n]).max()), 3) for i in range(0, 12 * 20 * n, n)]
# Captions: at most 40 letters. Prefer to break after a comma, and never leave one word alone.
from functools import lru_cache
SMALL = {'a', 'an', 'the', 'and', 'or', 'of', 'to', 'in', 'on', 'at', 'your', 'for', 'any', 'every'}
cues, sentence = [], []
def split(words):
    size = lambda i, j: len(" ".join(f[3] for f in words[i:j]))
    @lru_cache(None)
    def best(i):
        if i == len(words):
            return 0, ()
        options = []
        for j in range(i + 1, len(words) + 1):
            if size(i, j) > 40:
                break
            cost = 10 + (0 if words[j - 1][3][-1] in ",.?!" else 14) + (12 if size(i, j) < 11 and size(0, len(words)) > 14 else 0) + (8 if j < len(words) and words[j - 1][3].lower() in SMALL else 0) + (40 - size(i, j)) ** 2 / 1000
            options.append((cost + best(j)[0], (j,) + best(j)[1]))
        return min(options)
    i = 0
    for j in best(0)[1]:
        cues.append(words[i:j])
        i = j
for f, after in zip(flat, flat[1:] + [None]):
    sentence.append(f)
    if after is None or f[:2] != after[:2] or f[3][-1] in ".?!":
        split(sentence)
        sentence = []
(here / "data.js").write_text("window.CUES=" + json.dumps([[dict(w=f[3], a=round(f[4], 2), b=round(f[5], 2)) for f in c] for c in cues]) + ";window.PEAKS=" + json.dumps(peaks))
stamp = lambda t: f"{int(t // 3600):02}:{int(t // 60) % 60:02}:{int(t % 60):02},{int(t * 1000) % 1000:03}"
(here / "captions.srt").write_text("\n".join(f"{i}\n{stamp(c[0][4])} --> {stamp(c[-1][5])}\n{' '.join(x[3] for x in c)}\n" for i, c in enumerate(cues, 1)))
last = None
for f in flat:
    if (f[0], f[1]) != last:
        print(f"{f[0]:8} {f[1]} {f[4]:7.2f}  ", " ".join(f"{x[3]}@{x[4]:.1f}" for x in flat if x[0] == f[0] and x[1] == f[1]))
        last = (f[0], f[1])
