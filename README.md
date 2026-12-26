<p align="center">
  <img src="assets/icon.svg" width="144" height="144" alt="Macri app icon">
</p>
<h1 align="center">Macri</h1>
<p align="center"><b>The screen recorder for noncommercial use for Mac that zooms in for you.</b></p>
<p align="center">
  <a href="../../releases/latest">Download</a> ·
  <a href="#use-it">Use it</a> ·
  <a href="#build-it">Build it</a> ·
  <a href="CONTRIBUTING.md">Contribute</a>
</p>
<p align="center">macOS 15 or later · Apple silicon and Intel · PolyForm Noncommercial License 1.0.0</p>

![The Macri editor with a zoomed product demo, a camera picture and a timeline](web/static/editor.webp)

Record your screen, voice and camera, draw while you talk, and get automatic zooms on your clicks. The editor opens when you stop. No account, watermark, analytics or upload.

## What it does

| | |
|---|---|
| **Record** | Screen, window or area, up to 4K and 60 fps, with Mac sound, microphone and camera on separate tracks |
| **Draw live** | Pen, highlighter, arrows, shapes, step numbers, spotlight and blur, all editable later |
| **Auto zoom** | Clicks become zooms you can move, resize or delete |
| **Edit** | Split, trim, change clip speed, cut pauses, clean up voice, add music |
| **Captions** | Speech recognition on your Mac, SRT import and export |
| **Look** | Backgrounds, padding, corners, shadow, crop, logo and camera styles |
| **Export** | MP4 (H.264 or HEVC) or GIF up to 60 seconds |

![The Macri recording bar with Screen, Window, Area, Mic, Mac sound, Camera and Record](web/static/recorder.webp)

## Use it

1. Download `Macri.zip` from [Releases](../../releases/latest) and move Macri to your Applications folder.
2. Open it. Apple has not notarized this version, so macOS shows a warning. Choose **Done**, then open System Settings, **Privacy & Security**, and choose **Open Anyway**.
3. Follow the setup assistant. Only screen recording is required.
4. Choose Screen, Window or Area in the bar at the bottom, then press **Record**.
5. Press **Stop**. Check the zooms and press **Export**.

| Shortcut | Works in any app |
|---|---|
| `⌃⌥R` | Start or stop recording |
| `⌃⌥P` | Pause or continue |
| `⌃⌥D` | Draw on the screen |
| `⌃⌥X` | Clear drawings |

In the editor, `Space` plays, `⌘B` splits, `⌫` deletes, and the arrow keys move one frame, or one second with Shift. Recordings are saved in `~/Movies/Macri`. Speech recognition has no Bangla, so type or import those captions.

## Build it

You need Xcode 16 or later. Xcode 26 adds the glass design. There are no dependencies to install.

```sh
bash scripts/build.sh
open dist/Macri.app
```

Set `MACRI_ARCHS=arm64` for a faster build. The app is signed for local use only.

## Privacy

Project JSON stores the source path, edit settings and click coordinates with timestamps. It references the original movie, overlay files and any separate camera recordings. Keep these files with the project. Enabling pointer smoothing saves sampled positions even if click zoom is off. Speech processing uses temporary local audio files and requires on-device recognition. Keep the original movie and associated layers beside the project when moving computers. The optional click sampler reads the left button during recording and saves positions within the capture bounds. It may miss brief clicks or include clicks over other windows. Turn it off to avoid collecting these positions. Shortcut display is off by default and needs Input Monitoring permission. It keeps only key combinations with ⌘ or ⌃ and never ordinary typing. Nothing is uploaded. Blur and masks affect the edited video only. Inspect the entire export before sharing and keep raw recordings private.

## Test it

These scripts need a recent FFmpeg on PATH. Test files stay under .build.

| Script | Checks |
|---|---|
| `scripts/features.sh` | Time mapping, rendered pixels, audio processing, editor, autosave and export. Runs four suites in parallel. |
| `scripts/clicks.sh` | Real mouse and key events on the interface in a test window. |
| `scripts/live.sh` | Screen capture of a test window. Modes are set in `MACRI_TEST_MODES`: 30, 60, pause, sleep, draw, faults, moving, area, 4k, disconnect. |
| `scripts/test.sh` | Export regressions with synthetic media. |
| `scripts/drift.sh` | Five-minute audio and video timing. |
| `scripts/shots.sh` | Pictures of every screen for review. |
| `scripts/hardware.sh` | Camera, microphone and speech on a real Mac. Needs permission prompts. |

Before public release, verify on real Macs with and without permissions, multiple displays, Retina scaling, long takes, simultaneous microphone and system audio, 60 fps, HEVC, rotated imports, disk exhaustion and interrupted recording. Measure memory, energy, frame drops and audio drift. Test on both processor families before claiming support for both. The local build is ad hoc signed. For public distribution, set SIGN_IDENTITY to a Developer ID Application identity, build, notarize the ZIP with notarytool, staple the app, repackage and verify Gatekeeper on a clean Mac.

See [QA.md](QA.md) for measured results, reproduction steps and release gates. The main track contains cuts from one source movie. A moving window can misalign the pointer. When signing credentials and release approval are available, scripts/release.sh builds, submits the app to Apple for notarization, staples and checks the signed artifact. It expects SIGN_IDENTITY and NOTARY_PROFILE.

## Website

The pages in `web/` are built with Python and no packages. Run `python3 web/build.py`, then `python3 -m http.server -d site`. The GitHub Pages workflow publishes them and fills in the address, canonical links and sitemap. Set `url` in `web/site.json` if you use your own domain. `scripts/pictures.sh` makes the product pictures again.

## Contribute

Read [CONTRIBUTING.md](CONTRIBUTING.md) for the steps and a map of the code. Report security problems as described in [SECURITY.md](SECURITY.md).

## License

[PolyForm Noncommercial 1.0.0](LICENSE)
