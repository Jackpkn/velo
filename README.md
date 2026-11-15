# Velo

A fast, native screen recorder for macOS. It does what Loom does, but runs entirely on your Mac: no account, no subscription, no uploads.

- **Screen, window or area** capture via ScreenCaptureKit, with hardware H.264/HEVC encoding
- **Camera bubble** you can drag, resize (double-click) and hide (right-click). It appears in the video exactly as you see it
- **Mic + system audio**, mixed into a single track that plays correctly everywhere
- **Floating control bar** with timer, pause/resume, stop and discard. It is never recorded
- **3-2-1 countdown**, **global hotkeys** (no Accessibility permission needed)
- **Library** with instant playback, **frame-accurate trim**, one-click **Copy Video** (paste into Slack, Mail…), reveal and delete
- **Auto-zoom (Screen Studio-style):** Velo records your clicks and smoothly zooms in on each one, pans between clicks that are close together, and zooms back out. Preview it live in the Library, pick 1.5× / 2× / 2.5×, and export. It combines with trimming

| Shortcut | Action |
|---|---|
| ⌥⇧R | Start / stop recording (cancels during countdown) |
| ⌥⇧P | Pause / resume |

Recordings are saved to `~/Movies/Velo`.

## Requirements

- macOS 15 or later (Apple Silicon or Intel)
- Swift 6 toolchain: full Xcode **or** just the Command Line Tools (`xcode-select --install`)

No third-party dependencies, only Apple frameworks.

## Build & run

```sh
scripts/setup-signing.sh                 # once: stable local signing identity
scripts/build-app.sh --install           # build, sign, copy to /Applications
open /Applications/Velo.app

scripts/test.sh                          # unit + media pipeline tests
```

On first use macOS asks for **Screen & System Audio Recording**, **Camera** and **Microphone** access. After you grant Screen Recording, quit and reopen Velo once.

> **Why `setup-signing.sh`?** macOS ties privacy permissions to an app's code signature. Without a stable identity, every rebuild looks like a new app and macOS asks again. The script creates a local self-signed certificate (login keychain, used only to sign Velo) and clears Velo's stale permission entries. Always launch the copy in `/Applications`; Velo also refuses to run twice.

## Performance

Measured on this Mac (Apple Silicon, macOS 27):

| State | CPU | Memory |
|---|---|---|
| Idle in menu bar / recorder open, camera off | **0.0%** | **30 MB** |
| App size on disk | | **1.6 MB** |

- Capture goes ScreenCaptureKit → hardware encoder (VideoToolbox) as IOSurfaces: no pixel copies and no CPU encoding.
- Stopping a recording only *copies* the video while mixing audio, so it takes seconds and nothing uploads.
- The camera bubble's cost is dominated by **macOS camera effects** (Portrait blur, Studio Light, etc.), which macOS runs as ML on every frame inside the app. With Portrait on we measured ~40% CPU. The recorder window shows active effects with a **Change…** button, since only the user can toggle them. Gesture reactions are off by default.

## Architecture

```
Sources/
  VeloCore/            Pure domain logic, no UI. Fully unit tested.
    RecordingTimeline    host-clock → file-time mapping, pause removal
    RecordingOptions     persisted preferences, encoder sizing
    InteractionLog       click sidecar format + mapping
    RecordingLibrary     on-disk layout, naming, listing, trash
    TrimRange            trim handle constraints, duration formatting
    Media/               CaptureWriter (realtime encode), MediaProcessor (mixdown, trim)
    Zoom/                ZoomPlanner/ZoomTimeline (click → camera path), ZoomRenderer (Core Image)
  Velo/
    App/                 entry point, AppDelegate, menu bar
    Recording/           RecordingCoordinator, the state machine that orchestrates everything
    Capture/             SCStream → CaptureWriter (realtime) → MediaProcessor (finalize/trim)
    Camera/              AVCaptureSession + circular bubble window
    Interaction/         global click monitor
    Library/             library window, player, trim slider
    UI/                  recorder window, control bar, countdown, area selector
    Support/             permissions, devices, hotkeys, overlay panels
```

**Recording pipeline**

```
SCStream ──screen──▶ CaptureWriter ──(.mov, separate system/mic tracks)──▶ MediaProcessor ──▶ final .mp4
        ──audio───▶     │ pause-aware retiming via RecordingTimeline          video passthrough,
        ──mic─────▶     │                                                     audio mixdown → AAC
ClickMonitor ───────────┴──── same timeline ──▶ .velo.json sidecar
```

Design choices:
- **The camera bubble is a real window** that ScreenCaptureKit records, so there is no compositing step and what you see is what you get. Velo's own controls are excluded from the capture filter.
- **Realtime path stays minimal.** Audio sources go to separate tracks while recording; mixing happens in a fast offline pass (video is copied, not re-encoded).
- **One clock.** Writer, timer and click log all use `RecordingTimeline`, so pauses never desync anything.
- **Non-destructive editing.** Zoom is a render-time effect driven by the click sidecar, so the original recording is never changed. The planner times each zoom to land exactly on its click, and bursts of clicks become a single zoom that pans.

## Roadmap

- Manual zoom editing (add/remove/move zoom segments on the timeline)
- Cursor smoothing and enlarged cursor
- Background blur / backgrounds and padding for window recordings
- Transcripts + captions (on-device Speech framework)
- Shareable links (optional self-hosted upload)
- Drawing/annotation while recording
