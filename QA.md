# Macri 0.6.0 verification

One Apple Silicon Mac, macOS 26.7.3. All captures used Macri's own test windows.

| Check | Result |
|---|---|
| `features.sh` | All four suites passed: model, render, audio and editor. Drawings, blur, spotlight, crop, zoom, cursor follow, camera colors, backgrounds, logo and shortcut badges are checked by decoding rendered pixels. |
| Voice cleanup | Output stays within 30 ms of the input and lowers the noise floor. Tested with synthetic speech and pink noise. |
| `clicks.sh` | Drawing, moving and resizing shapes, dragging the camera, timeline bars, trimming, keyboard shortcuts and typing in fields passed with real mouse and key events. |
| `live.sh` | Short captures passed for 60 fps, 4K, area, pause, sleep handler, moving window, closed window, denied microphone, low disk, drawing, eraser and discard. |
| 1080p, target 60 | 361 frames in 6.32 s, about 57 fps, peak 58 MB. |
| 4K, target 30 | 188 frames in 6.41 s, about 29 fps, peak 56 MB. |
| `drift.sh`, five minutes | Median audio offset 20 ms, start-to-end change 0.19 ms, largest difference 25 ms. |
| App size | 4.5 MB universal app, 3.9 MB disk image. |

The interface redesign (recording bar, setup assistant, tours, library) was checked with `features.sh` (101 checks), `clicks.sh` (33 checks), `test.sh`, the pause and draw modes of `live.sh`, and pictures from `shots.sh`. In a packaged copy without permissions, the first launch, setup steps, library and the redirect from New recording to setup worked. With permissions granted, the packaged app was checked from the new bar: resuming setup after macOS reopened the app, the window picker, options, a 10.7 s full-screen take with microphone and camera, area selection, discard, the editor tour and the library. Macri's own controls did not appear in the take. Two layout flaws found there (an empty strip above the editor and a tour highlight that jumped) are fixed in the source and checked in a separate copy.

Found and fixed during this round: the play button stayed on Pause after the video ended, Live Text analyzed paused frames, the drawing toolbar was wider than its window, still screens rendered at very low frame rates, a recording started with the main window closed did not open the editor, and Macri's own controls could enter a full-screen recording when its main window was closed.

## Not verified in 0.6.0

- Microphone and camera menus with more than one device.
- Multiple displays, Intel, macOS 15 and a clean-machine install.
- Developer ID signing, notarization and Gatekeeper.

# Earlier results: 0.3.0

## Real hardware

Tested on one Apple Silicon MacBook Air with FaceTime HD Camera, built-in microphone and speakers. The separate Macri QA bundle uses the same Recorder, FaceCamera, Transcriber, Render and export sources. Only the test target includes playback from its own process in system audio. The application normally excludes its own audio. Camera and microphone permission grants to the test bundle do not transfer to Macri.

| Check | Result |
|---|---|
| Separate camera and microphone | A 1280×720 camera frame decoded and microphone samples were nonzero. The initial camera started about 1.37 seconds late. Camera capture now starts before screen capture and the editor trims the lead-in. |
| Final combined run | Two captures with one pause, two 1280×720 webcam segments and two separate mono microphone files. Microphone RMS measured 473.7 and 467.2 in signed 16-bit equivalent units. System audio RMS measured 486.6. |
| Timestamp alignment | Camera trims of 341 and 301 ms. Microphone trims of 49 and 70 ms. Both layers start at the segment boundaries on the edit timeline. No independent lip-sync calibration was performed. |
| English captions | The first joined recording missed all five reference words. After segment-aware recognition and 16 kHz mono normalization, each segment matched all five reference words. Four cues and nonempty SRT output. This is a short test of synthetic speech captured from actual system playback. It does not establish word error rate or language coverage. |
| Mixed export | Captured 10.630 s, exported 10.653 s. Length difference about 23 ms. Duration difference is not a measure of audio sync. |
| Privacy | Test media, including the combined export, was removed after processing. Only numerical results and nonpersonal fixtures are retained. |
| Screen and crop | Own-window capture at 3840×2160 produced 188 frames in 6.442 s. The 640×360 point selection produced 1280×720. The QA crop restricts the filter to the test window. A window move was reflected in pointer bounds. |
| Video export | Both H.264 and HEVC outputs at 3840×2160 passed. Rotation metadata produced a 360×640 silent export. GIF, invalid clip, missing layer, absent audio and retimed cue checks passed. |
| Failure handling | Simulated microphone denial, low disk and countdown cancellation passed. A silent input produced no speech in the earlier speech test. A cross-process capture attempt received an actual macOS privacy denial. |

The QA hardware script plays an English reference at reduced player volume. Its device modes make short camera and microphone recordings. Choose only the desired mode. macOS may require new permission prompts after recompilation. Never distribute the .build directory. If a diagnostic process is forcibly terminated, its private-media directory can remain until removed.

```sh
bash scripts/hardware.sh --sound --pause --speech
bash scripts/hardware.sh --combined --speech
MACRI_SECONDS=3 MACRI_TEST_MODES="faults moving area 4k" bash scripts/live.sh
bash scripts/external.sh
```

## Remaining release gates

- macOS denied Screen & System Audio Recording to Macri Window Check. The cross-process fixture needs a user-granted permission. Verify the packaged app's own permission flow, full-display and other-app recording, and real pointer interaction separately.
- Multiple monitors, Intel, macOS 15, physical device disconnection, actual sleep/wake, extended A/V drift, low-memory stress and a clean-machine install remain unverified. One monitor and one Mac were available. The sleep handler requests a pause, but macOS can suspend the process before it finishes.
- The local build is ad hoc signed. Apple Development and Apple Distribution identities were present, but no Developer ID Application identity. Apple notarization and clean-machine Gatekeeper verification remain outstanding. Some synchronous AVFoundation metadata APIs still issue deprecation warnings.

## Historical 0.2.0 baseline

Apple Silicon, macOS 26.7.3. Run from an interactive session with Xcode, ffmpeg and ffprobe available. The recorder test launches a dedicated animated AppKit window, uses ScreenCaptureKit's current-process content list and selects that exact window ID. No other windows, camera, system audio, microphone or pointer events are captured in this test. Numbers include the test window and animation running in the same process. They do not measure the full SwiftUI app or separate system services.

| Recording | Duration | Frames | Effective FPS | Peak RSS |
|---|---:|---:|---:|---:|
| 1080p, target 30 | 6.373 s | 185 | 29.03 | 49.6 MiB |
| 1080p, target 60 | 6.068 s | 344 | 56.69 | 51.4 MiB |
| 1080p, two 3 s segments and a 2 s pause | 6.193 s | 182 | 29.39 | 53.2 MiB |
| 1080p, target 60, sustained | 120.453 s | 6893 | 57.23 | 50.1 MiB |

The long take used 8.75 s user and 2.64 s system CPU over 122.1 s wall time. Median presentation interval 16.67 ms, 95th percentile 20 ms, maximum 61.67 ms. One interval exceeded 50 ms. Packet DTS increased throughout. Decoding with the original demuxer time base passed. Fixed time base conversion in FFmpeg's default null muxer showed duplicate output timestamp warnings. These are variable frame rate files. Target rates are ceilings.

The joined movie was edited with a generated test overlay, supplied cursor points, a timed caption and a test tone. H.264 and HEVC exports produced 1080p video with AAC audio. Both measured 6.207 s. A separate trim and speed test yielded 360×640 output with audio. Animated GIF export produced 10 frames for one second. The test checked the retimed SRT string and JSON round trip. The bundled UI opened the actual take and allowed adding and deleting a caption. The ZIP was extracted and its ad hoc signature verified.

### Baseline reproduction

```sh
bash scripts/live.sh
MACRI_SECONDS=120 MACRI_TEST_MODES=60 bash scripts/live.sh
bash scripts/test.sh
```

Pass the absolute path of the joined movie to scripts/test.sh to use it for the overlay tests. Results go into unique directories inside .build. Capture tests require the desktop session. No performance guarantee is implied by one machine.

## Real recordings in the packaged app (2026-12-26)

Recorded with the packaged app on an Apple silicon MacBook Air with Stage Manager on.

| Check | Result |
|---|---|
| Area, 16.3 s | Passed. The movie decodes cleanly. |
| Full screen with microphone and camera, 39.4 s | Passed. The control bar, camera bubble and drawing layer stayed out of the movie. |
| Microphone sync | 75 ms after system audio, steady across six ticks. 33.5 ms is speaker latency. 41.7 ms was uncorrected microphone latency. |
| Resume with the camera on | **Failed.** Adding the camera preview ended the new camera recording. |
| Window with Stage Manager on | **Failed.** It recorded the tilted side-strip thumbnail on black. |
| Processor use while recording | About 40 to 50%. The hidden main window redrew ten times a second. |

Fixes made afterwards:

- The camera preview joins the session before recording starts.
- The chosen window is brought forward and measured once it settles. Stage Manager's own windows are no longer listed.
- Microphone timestamps are corrected by the latency the device reports.
- The clock and level meter update without redrawing the main window.
- `Info.plist` asks macOS to start with camera hand-gesture reactions off. The third round shows this did not take effect on this Mac.

Second round, with the fixed app:

| Check | Result |
|---|---|
| Full screen with microphone and camera, paused and resumed, 39.3 s | Passed. Both parts have camera and microphone, and the joined movie decodes cleanly. |
| Microphone sync | 14 to 22 ms after system audio in both parts. |
| Processor use while recording | About 25 to 40%, mostly macOS reaction detection. |
| Window picker | Passed. Only real app windows are listed. |
| Window with Stage Manager on | **Failed again.** macOS ignored the request to bring the window forward while Macri was in the background. |

Macri now asks Launch Services to bring the window forward. A separate test app confirmed this from the background with Finder and System Settings.

Third round, with that version:

| Check | Result |
|---|---|
| Finder window with microphone and camera, Stage Manager on, started from the background, 27.2 s | Passed. The window came forward and was recorded at full size (1842 × 986, about 58 fps). |
| Sound in window mode | Only the recorded app's sound is captured. The test ticks played by another app were left out, so microphone sync was not measured in this mode. |
| Processor use with the camera on | About 38%. macOS gesture detection was still running. People can turn Reactions off from the green camera icon in the menu bar. |

Fourth round (2026-12-27), same app, with TextEdit in front:

| Check | Result |
|---|---|
| Start, pause, resume, draw, clear and stop shortcuts | Passed. All were pressed while TextEdit was in front. |
| Recorded keystrokes | Shortcuts such as ⌘A were saved and drawn in the export. The typed word "plain" was not saved. **Problem:** Macri's own ⌃⌥D, ⌃⌥X and ⌃⌥P were saved too. |
| MP4 export, 1080p, 29.4 s | Passed. 1920 × 1248, 30 fps, 883 frames, sound included, decodes cleanly. Ready in about 6 seconds. |
| GIF export, Medium | **Failed.** It decoded cleanly but played for 30.9 s instead of 29.4 s, because every frame delay was rounded up. The file was 60 MB. |
| Timeline after a resume | **Problem:** the second microphone and camera parts went to new rows below the visible area. |
| Opening the editor | **Problem:** the video name was selected, so typing could replace it. |
| Options after a restart | **Problem:** "Show keyboard shortcuts" was lost when Macri quit before a recording was started with the button. |

All five problems are fixed. Fifth round, with the fixed app:

| Check | Result |
|---|---|
| GIF export, Medium, 20 s test video | Passed. 300 frames play for exactly 20.00 s. The file was 14 MB. |
| Timeline of a two-part project | Passed. Both microphone parts share one row and both camera parts share the next, all visible. A generated project was used, not a new recording. |
| Opening the editor | Passed. The video name is not selected. |
| Options after quitting | Passed. "Show keyboard shortcuts" was saved when Macri quit. |
| Macri's own shortcuts left out of the video | Passed in a 25.4 s recording with microphone and camera, paused and resumed. ⌘A, ⌘→ and ⌘← were saved; ⌃⌥D, ⌃⌥X, ⌃⌥P and the typed word were not. |
| Timeline after that resume | Passed. One microphone row and one camera row, both visible. |

Still not checked in the packaged app: Copy to clipboard, choosing a second camera or microphone, several displays, Intel, macOS 15, a clean Mac and notarization.
