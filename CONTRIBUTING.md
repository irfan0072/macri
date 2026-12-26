# Contributing to Macri

Thank you for helping. Bug reports, tests on other Macs, design ideas and code are all welcome.

## Report a problem

Open an issue with the steps, your macOS version and your Mac model. Issues are public, so leave out private recordings.

The most useful tests right now: Intel Macs, macOS 15, several displays, and more than one microphone or camera.

## Change the code

You need macOS 15 or later and Xcode 16 or later. The glass design needs Xcode 26; older versions build a plain blurred look. The tests also need FFmpeg (`brew install ffmpeg`).

1. Fork the repository and create a branch.
2. Run `MACRI_ARCHS=arm64 bash scripts/build.sh`, then open `dist/Macri.app`.
3. Make one focused change.
4. Run `scripts/features.sh`, `scripts/clicks.sh` and `scripts/test.sh`.
5. Open a pull request and say what changes for the person using the app.

macOS ties permissions to the exact build. After a rebuild, quit Macri, run `tccutil reset All org.macri.recorder`, and go through the setup assistant again.

## Where things are

| Path | Contents |
|---|---|
| `Sources/Macri/Recorder.swift`, `Take.swift`, `Sound.swift` | Screen, camera and audio capture |
| `Sources/Macri/Launcher.swift`, `Hud.swift`, `Setup.swift`, `Tour.swift` | Recording bar, controls, permissions and tours |
| `Sources/Macri/Editor.swift`, `Timeline.swift`, `Inspector.swift` | Editing |
| `Sources/Macri/Render.swift`, `Marks.swift`, `Layers.swift` | Preview and export pictures |
| `scripts/` | Build, tests and product pictures |
| `web/` | Website source |

## Style

- Swift only, with no third-party packages.
- Write interface text in plain words and short sentences.
- Never add analytics, accounts or uploads.

Contributions are published under the [PolyForm Noncommercial License 1.0.0](LICENSE).

Submit only work you have the right to share. By contributing, you offer your contribution under the [PolyForm Noncommercial License 1.0.0](LICENSE). You retain copyright in your work. Identify third-party material and its license before including it. Do not submit proprietary assets, recordings of other people or code copied from closed-source software.

Be respectful. Discuss the change and provide reproducible examples.
