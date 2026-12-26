# Macri

**Source available for noncommercial use.** Read the [PolyForm Noncommercial License 1.0.0](LICENSE) before using, modifying or distributing this software. Commercial use, including selling the application or offering it as part of a commercial service, requires separate permission from the relevant rights holders unless otherwise permitted by the license or applicable law. Keep the license and required notices with copies.

This public snapshot contains the application code from local revision `a820707`. The app, source directory, build products and project extension still use **Macru**. The repository is named **Macri**.

[Contribute](CONTRIBUTING.md) · [Request a feature](https://github.com/irfan0072/macri/issues/new?template=feature.md) · [Report a bug](https://github.com/irfan0072/macri/issues/new?template=bug.md) · [Report a security issue privately](SECURITY.md)

A native macOS screen recorder and video editor. Version 0.5.0. SwiftUI, ScreenCaptureKit, AVFoundation and Core Image. There are no third-party runtime dependencies, accounts, analytics or subscription checks.

## Build locally

Use macOS 15 or later and Xcode 16 or later. Run these commands from the extracted source folder.

```sh
bash scripts/build.sh
open dist/Macru.app
```

The script builds a universal app and signs it locally by default. Set `MACRU_ARCHS=arm64` for a faster development build.

## Record

1. Open Macru. The first time, a setup assistant walks through the permissions: screen recording is required, while microphone, camera and shortcut display are optional. It continues where it left off after macOS reopens the app.
2. A small floating bar appears at the bottom of the screen. Choose Screen, Window or Area and turn Mic, Mac sound and Camera on or off. Options holds quality, frame rate, countdown, cursor and shortcut display. Drag the bar to move it and press Escape to close it. The menu bar icon and the Dock icon bring it back.
3. Press Record, or ⌃⌥R from any app to start with the last settings. The bar is replaced by the recording controls: time, microphone level, pause, draw and discard.
4. Press ⌃⌥D to draw on the screen: pen, highlighter, arrow, line, rectangle, ellipse, step numbers, spotlight, blur and eraser. ⌃⌥X clears drawings. ⌃⌥P pauses.
5. Stop with the bar, the menu bar or ⌃⌥R. The editor opens by itself.

Drawings are saved as editable objects, not burned into the footage. They can be moved, restyled, retimed or removed later. Blur drawn during recording is applied in the edited video only. The raw movie still contains the original picture.

## Edit

- Every edit is saved automatically. Your videos (⌘L) lists recordings and projects. A short tour explains the editor the first time. Replay it from the Help menu.
- Quick polish in the Style panel has auto zoom, cut pauses, clean voice and captions.
- Timeline: split (⌘B), trim by dragging clip edges, reorder, delete (⌫) and change the speed of one clip. Space plays. Arrow keys step one frame, or one second with Shift.
- Cut pauses removes silent parts. The threshold adapts to the room noise.
- Zoom: clicks become editable zoom blocks. Drag blocks to move or resize them, pick a focus point or follow the cursor.
- Style: looks you can save, gradients, custom colors, image backgrounds, padding, corners, shadow, crop, frame shape and logo.
- Draw: the recording tools plus text labels. Camera: drag to place, circle, square or full picture, mirror and border.
- Captions: on-device speech recognition, SRT import and export, text size and position. Apple does not offer Bangla recognition, so type or import those captions.
- Audio: noise reduction with Apple's sound isolation, separate volumes and added music with fades.
- Export MP4 (H.264 or HEVC, up to 4K and 60 fps) or GIF up to 60 seconds. Save or copy to the clipboard.

Recordings are stored in ~/Movies/Macru. Projects for imported videos and cleaned audio are stored in ~/Library/Application Support/Macru.

## Privacy

Project JSON stores the source path, edit settings and click coordinates with timestamps. It references the original movie, overlay files and any separate camera recordings. Keep these files with the project. Enabling pointer smoothing saves sampled positions even if click zoom is off. Speech processing uses temporary local audio files and requires on-device recognition. Keep the original movie and associated layers beside the project when moving computers. The optional click sampler reads the left button during recording and saves positions within the capture bounds. It may miss brief clicks or include clicks over other windows. Turn it off to avoid collecting these positions. Shortcut display is off by default and needs Input Monitoring permission. It keeps only key combinations with ⌘ or ⌃ and never ordinary typing. Nothing is uploaded. Blur and masks affect the edited video only. Inspect the entire export before sharing and keep raw recordings private.

## Verification and release

These scripts need a recent FFmpeg on PATH. Test files stay under .build.

| Script | Checks |
|---|---|
| `scripts/features.sh` | Time mapping, rendered pixels, audio processing, editor, autosave and export. Runs four suites in parallel. |
| `scripts/clicks.sh` | Real mouse and key events on the interface in a test window. |
| `scripts/live.sh` | Screen capture of a test window. Modes are set in `MACRU_TEST_MODES`: 30, 60, pause, sleep, draw, faults, moving, area, 4k, disconnect. |
| `scripts/test.sh` | Export regressions with synthetic media. |
| `scripts/drift.sh` | Five-minute audio and video timing. |
| `scripts/shots.sh` | Pictures of every screen for review. |
| `scripts/hardware.sh` | Camera, microphone and speech on a real Mac. Needs permission prompts. |

Before public release, verify on real Macs with and without permissions, multiple displays, Retina scaling, long takes, simultaneous microphone and system audio, 60 fps, HEVC, rotated imports, disk exhaustion and interrupted recording. Measure memory, energy, frame drops and audio drift. Test on both processor families before claiming support for both. The local build is ad hoc signed. For public distribution, set SIGN_IDENTITY to a Developer ID Application identity, build, notarize the ZIP with notarytool, staple the app, repackage and verify Gatekeeper on a clean Mac.

See [QA.md](QA.md) for measured results, reproduction steps and release gates. The main track contains cuts from one source movie. A moving window can misalign the pointer. When signing credentials and release approval are available, scripts/release.sh builds, submits the app to Apple for notarization, staples and checks the signed artifact. It expects SIGN_IDENTITY and NOTARY_PROFILE.

## Contributing

Include reproducible steps, macOS version and a privacy-safe fixture with bug reports. Run the export test before submitting changes. Use the feature request template in .github for proposals.

Run `bash scripts/site.sh` to refresh the source download in site/. Publish that directory as static files when ready. A GitHub Pages project at /macri/ links to its own issue form. Other deployments offer a local feedback template until a feedback endpoint is configured.
