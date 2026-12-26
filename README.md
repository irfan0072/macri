<p align="center">
  <img src="assets/readme/hero.webp" width="100%" alt="Macri: screen recordings people can follow. The Macri editor shows a zoomed product demo, a camera picture and a timeline.">
</p>

<h1 align="center">Macri</h1>

<p align="center">
  A small, native screen recorder and editor for Mac.<br>
  Free for noncommercial use. No account, watermark or upload.
</p>

<p align="center">
  <a href="https://github.com/irfan0072/macri/releases"><img src="https://img.shields.io/badge/Download-for_Mac-6a55ff?style=for-the-badge&logo=apple&logoColor=white" alt="Download for Mac"></a>
</p>

<p align="center">
  <a href="#use-it">Use it</a> &nbsp;·&nbsp;
  <a href="#everything-it-does">Features</a> &nbsp;·&nbsp;
  <a href="#build-it">Build it</a> &nbsp;·&nbsp;
  <a href="CONTRIBUTING.md">Contribute</a> &nbsp;·&nbsp;
  <a href="#license">License</a>
</p>

<br>

## Click, and it zooms

Record as usual. Macri turns your clicks into zooms and opens the video ready to edit. Your camera and captions are there if you want them.

<p align="center">
  <img src="assets/readme/demo.webp" width="100%" alt="Animated demo: the pointer clicks a chart bar and then a Share report button. The video zooms in on each click, with captions and a round camera picture.">
</p>

## Start from one small bar

Choose the screen, a window or an area. Turn on your microphone, Mac sound and camera, then press Record.

<p align="center">
  <img src="assets/readme/recorder.webp" width="100%" alt="Macri recording bar with Screen, Window, Area, Mic, Mac sound, Camera, Options, Videos and Record">
</p>

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="assets/readme/drawn.webp" alt="A recording with a yellow box, a red arrow and numbered steps drawn on it">
      <h3>Draw while you talk</h3>
      <p>Pen, arrows, shapes, step numbers, spotlight and blur. Every drawing stays editable after you stop.</p>
    </td>
    <td width="50%" valign="top">
      <img src="assets/readme/polish.webp" alt="The editor's side panel with Auto zoom, Cut pauses, Clean voice, Captions, looks and backgrounds">
      <h3>Polish in a few clicks</h3>
      <p>Cut pauses, clean up your voice, add captions and pick a look.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="assets/readme/library.webp" alt="The Your videos screen with a grid of recordings">
      <h3>Find every video again</h3>
      <p>All recordings are in one place and saved as you edit.</p>
    </td>
    <td width="50%" valign="top">
      <img src="assets/readme/setup.webp" alt="The setup assistant explaining how to allow screen recording">
      <h3>Get help with permissions</h3>
      <p>A setup assistant shows each macOS step the first time.</p>
    </td>
  </tr>
</table>

## Everything it does

| Step | What you get |
|:--|:--|
| **Record** | Screen, window or area, up to 4K and 60 fps. Mac sound, microphone and camera are saved on separate tracks. |
| **Zoom** | Automatic zooms on clicks. Move, resize, delete, add your own or follow the cursor. |
| **Draw** | Pen, highlighter, line, arrow, box, circle, step numbers, spotlight and blur. |
| **Edit** | Split, trim, change clip speed, cut pauses, clean up voice and add music with fades. |
| **Captions** | Speech recognition on your Mac, with SRT import and export. Bangla is not recognized, so type or import it. |
| **Style** | Backgrounds, padding, corners, shadow, crop, logo and camera shapes. |
| **Export** | MP4 in H.264 or HEVC, or a GIF of up to 60 seconds. |

## Use it

You need macOS 15 or later. The app is built for Apple silicon and Intel, but has only been tested on Apple silicon so far.

1. Get `Macri.dmg` from [Releases](https://github.com/irfan0072/macri/releases), open it and drag Macri onto the Applications folder. If there is no release yet, [build it](#build-it).
2. Open Macri and follow the setup assistant. Only screen recording is required.
3. Choose what to record and press **Record**.
4. Press **Stop**, check the zooms and press **Export**.

> [!IMPORTANT]
> Apple has not notarized Macri yet, so macOS shows a warning the first time. Choose **Done**, then open System Settings, **Privacy & Security**, and choose **Open Anyway**. Only do this for a copy from this repository.

### Shortcuts

| While recording, in any app | | In the editor | |
|:--|:--|:--|:--|
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>R</kbd> | Start or stop | <kbd>Space</kbd> | Play or pause |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>P</kbd> | Pause or continue | <kbd>⌘</kbd> <kbd>B</kbd> | Split |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>D</kbd> | Draw on the screen | <kbd>⌫</kbd> | Delete |
| <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>X</kbd> | Clear drawings | <kbd>←</kbd> <kbd>→</kbd> | Move one frame, or one second with <kbd>⇧</kbd> |

## Private by design

Recording, editing, captions and export happen on your Mac. Macri has no analytics and uploads nothing. Recordings are saved in `~/Movies/Macri`.

<details>
<summary>What Macri saves, and what to check before you share</summary>

<br>

- **Project file.** It stores your edits, the path of the video, and the times and positions of clicks. Turn off click zoom to leave clicks out. Cursor smoothing also saves the path of the pointer.
- **Shortcut display.** It is off by default and needs Input Monitoring. Only combinations with ⌘ or ⌃ are kept, never ordinary typing.
- **Captions.** Speech recognition runs on your Mac. macOS may download a speech model from Apple.
- **Blur.** It hides something in the exported video only. The original recording still shows it, so keep the original private and watch the whole export before you share it.
- **Moving a project.** Keep the original video, camera and sound files together with the project file.

</details>

## Build it

You need Xcode 16 or later. Xcode 26 adds the glass design. There are no dependencies to install.

```sh
git clone https://github.com/irfan0072/macri.git
cd macri
bash scripts/build.sh
open dist/Macri.app
```

Set `MACRI_ARCHS=arm64` for a faster build. Local builds are ad hoc signed, so macOS asks for permissions again after each rebuild.

Macri is written in Swift with SwiftUI, ScreenCaptureKit, AVFoundation and Core Image.

<details>
<summary>Tests</summary>

<br>

The tests need FFmpeg (`brew install ffmpeg`). Test files stay in `.build`.

| Script | Checks |
|:--|:--|
| `scripts/features.sh` | Timing, rendered pixels, sound, editor, autosave and export |
| `scripts/clicks.sh` | Real mouse and key events in a test window |
| `scripts/test.sh` | Export with synthetic media |
| `scripts/live.sh` | Screen capture of a test window. Set modes with `MACRI_TEST_MODES`: 30, 60, pause, sleep, draw, faults, moving, area, 4k, disconnect |
| `scripts/drift.sh` | Five minutes of audio and video timing |
| `scripts/hardware.sh` | Camera, microphone and speech on a real Mac |
| `scripts/shots.sh` | Pictures of every screen for review |

[QA.md](QA.md) lists measured results and what has not been tested yet.

</details>

<details>
<summary>Release, website and pictures</summary>

<br>

- **Disk image.** Run `scripts/build.sh`, then `scripts/dmg.sh`, to make `dist/Macri.dmg`.
- **Release.** `scripts/release.sh` builds, notarizes, staples and checks the app. It needs `SIGN_IDENTITY` with a Developer ID and `NOTARY_PROFILE`. A version tag such as `v0.6.0` makes GitHub build an ad hoc signed draft release.
- **Website.** Run `python3 web/build.py`, then `python3 -m http.server -d site`. The Website workflow publishes the pages to GitHub Pages. Set `url` in `web/site.json` for your own domain.
- **Pictures.** `scripts/pictures.sh` makes the website pictures. `scripts/readme.sh` makes the ones on this page. The people and numbers in them are invented.

</details>

## Contribute

Bug reports, design ideas and code are welcome. Tests on Intel Macs, macOS 15 and several displays help the most. Start with [CONTRIBUTING.md](CONTRIBUTING.md), which also has a map of the code. For security problems, follow [SECURITY.md](SECURITY.md).

## License

Macri is source available under the [PolyForm Noncommercial License 1.0.0](LICENSE). You may use, change and share it for noncommercial purposes.
