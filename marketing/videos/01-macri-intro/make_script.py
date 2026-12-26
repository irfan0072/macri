"""Writes script.json, voice.txt, caption.txt and voice-parts/ from the lines below."""
import json, re, shutil
from pathlib import Path

here = Path(__file__).parent
# Each scene is one Cartesia generation with one emotion: (id, emotion, picture, [(voice, caption)]).
SCENES = [
    ("hook", "frustrated", "A finished edit. The pointer presses Export and a payment page drops in. Rewind: the video exports, and a watermark stamps across it.", [
        ("You record your screen. You spend an hour editing. It finally looks right.", None),
        ("You press export... and a payment page appears.", None),
        ("Or worse, a big watermark sits right across your video.", None)]),
    ("reveal", "confident", "The payment page and the watermark fold away into the Macri logo. The coral dot lands last.", [
        ("There is a better way. Meet Macri.", None),
        ("It is a free screen recorder and video editor for Mac. No subscription, no watermark, and no account.", None)]),
    ("record", "enthusiastic", "The recording bar slides up. Screen, Window and Area light up in turn, then Mic, Mac sound and Camera. The timer runs, pauses and continues. Shortcut keys appear.", [
        ("It starts with one small bar. Choose your whole screen, a window, or just an area.", None),
        ("Add your microphone, your Mac's own sound, and your camera, each on its own track.", None),
        ("Record in up to 4K, at up to 60 frames per second, and pause whenever you like.", None),
        ("Keyboard shortcuts work in any app, and the bar never shows up in your video.", None)]),
    ("zoom", "amazed", "The key moment. The pointer clicks a small button and the picture glides in. Blue zoom bars appear on the timeline; one is dragged longer.", [
        ("Now watch this. You click something small... and Macri zooms in for you!", None),
        ("Move each zoom, resize it, or let it follow your cursor. Even the cursor can glide smoothly.", None)]),
    ("draw", "enthusiastic", "Pen, highlighter, arrow, box and numbers land on the screen. A spotlight dims the rest, a blur covers an address. After Stop, an arrow is picked up and moved.", [
        ("Want to point something out? Draw on your screen while you talk. Use a pen, a highlighter, arrows, shapes, and step numbers.", None),
        ("Put a spotlight on what matters, and blur what should stay private.", None),
        ("And after you stop, you can still change every drawing.", None)]),
    ("edit", "confident", "The editor. A clip splits, trims, moves and speeds up. Silent gaps close. The noisy waveform calms. Captions, music and key badges appear.", [
        ("When you stop, the editor is ready. Split, trim, reorder, and change the speed of any clip.", None),
        ("One click cuts the silent pauses. Another cleans up background noise.", None),
        ("Turn your speech into captions, and import or export them as subtitles.", None),
        ("Add music, fade it in and out, and show the shortcuts you press.", None)]),
    ("style", "happy", "One recording changes its look five times: background, corners, shadow, crop, logo. The camera picture glides to a new corner.", [
        ("Then make it yours. Pick a background, round the corners, add a shadow, crop the frame, or place your logo.", None),
        ("Your camera can sit wherever you like.", None)]),
    ("export", "content", "The export window. MP4 and GIF. The same Export button as in the hook, but this time the clean video simply arrives. It joins a library of videos.", [
        ("Now press export. Get an MP4 in up to 4K, or a GIF for a quick message.", None),
        ("No payment page. No watermark. Just your video.", None),
        ("Your edits save as you work, and every recording waits in one library.", None)]),
    ("private", "calm", "Dark, quiet scene. The Mac closes a soft circle around the recordings. The GitHub page of the project appears.", [
        ("And it all stays on your Mac. Macri uploads nothing, and never tracks you.", None),
        ("The source code is public on GitHub, so anyone can check.", None)]),
    ("end", "enthusiastic", "The setup assistant, then the logo, the address macri.itflor.com and Download for Mac. Small print: Free for noncommercial use. macOS 15 or later.", [
        ("Macri is free for personal use, on macOS 15 or later. A setup assistant helps you get started.", None),
        ("Download it today, at macri dot I T flor dot com.", "Download it today, at macri.itflor.com"),
        ("You press record. Macri takes care of the zoom!", None)]),
]
WORDS_PER_SECOND = 2.45

def clean(text):
    return re.sub(r"<[^>]*>", "", text)

parts = here / "voice-parts"
if parts.exists():
    shutil.rmtree(parts)
parts.mkdir()
total, scenes, voice, caption = 0, [], [], []
for i, (key, emotion, visual, lines) in enumerate(SCENES, 1):
    lines = [(v, c or v) for v, c in lines]
    count = sum(len(clean(v).split()) for v, _ in lines)
    assert all(re.search(r"[.?!]$", v) for v, _ in lines)
    text = f'<emotion value="{emotion}"/> ' + " ".join(v for v, _ in lines)
    (parts / f"{i:02}-{key}.txt").write_text(text + "\n")
    voice.append(text)
    caption.append("\n".join(c for _, c in lines))
    scenes.append({"id": key, "emotion": emotion, "visual": visual, "lines": [{"voice": v, "caption": c} for v, c in lines]})
    total += count
    print(f"{i:02} {key:8} {emotion:13} {count:3} words  ~{count / WORDS_PER_SECOND + 0.35 * len(lines):4.1f} s")
(here / "voice.txt").write_text("\n\n".join(voice) + "\n")
(here / "caption.txt").write_text("\n\n".join(caption) + "\n")
(here / "script.json").write_text(json.dumps({"title": "Macri intro", "brand": "macri", "language": "en", "sizes": [[1920, 1080], [1080, 1920]], "scenes": scenes}, indent=2) + "\n")
seconds = total / WORDS_PER_SECOND + 0.35 * sum(len(s[3]) for s in SCENES) + 0.5 * len(SCENES)
print(f"{total} words, about {int(seconds // 60)}:{int(seconds % 60):02}")
