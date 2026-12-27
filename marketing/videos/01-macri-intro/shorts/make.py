"""Cuts the intro into five Shorts. Writes ../short-N.html and shorts/sound-N.wav.

Each part is [from, to, last picture time] in seconds of the full video; cuts sit in the pauses of the voice.
"""
import json, os, subprocess, sys
from pathlib import Path
here = Path(__file__).resolve().parent
LINK, END = [122.72, 126.3, 125.97], [129.3, 131.3, 131.3]
CLIPS = {
    1: [[0, 19.76, 19.55], LINK, END],                          # payment page
    2: [[40.45, 51.3, 50.85], [126.5, 129.2, 128.72], LINK, END],  # auto zoom
    3: [[51.7, 66.4, 65.85], LINK, END],                         # drawing
    4: [[73.2, 95.25, 94.7], LINK, END],                        # editing
    5: [[95.35, 103.88, 103.65], [108.4, 116.1, 115.65], LINK, END],  # export and privacy
}
# Small moves that would be cut in half at the end of a part.
CHANGES = {
    1: [("[17.0, 17.9, 19.25]", "[17.0, 17.9, 18.95]")],  # strike "Account" before the cut
    4: [("['cam-3', 94.6,", "['cam-3', 999,"), ("[94.45, 1050, 405, 1]", "[999, 1050, 405, 1]")],  # the camera stays in its second place
}
if __name__ == "__main__":
    page = (here.parent / "index.html").read_text()
    for n, parts in CLIPS.items():
        # The page asks for clip time; the scenes keep the time of the full video.
        script = f"""<script>{{ const parts = {json.dumps(parts)}, full = window.render;
window.render = (u) => {{ let s = 0; for (const [i, [a, b, last]] of parts.entries()) {{ if (u < s + b - a || i === parts.length - 1) return full(Math.min(a + u - s, last)); s += b - a; }} }}; }}</script>"""
        text = page
        for old, new in CHANGES.get(n, []):
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        (here.parent / f"short-{n}.html").write_text(text + script)
        subprocess.run([sys.executable, str(here.parent / "soundtrack.py")], env=os.environ | {"SHORT": str(n)}, check=True)
        print(n, round(sum(b - a for a, b, _ in parts), 2), "s")
