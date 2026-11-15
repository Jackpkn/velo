# Velo

A fast, native screen recorder and editor for macOS: Loom-style recording plus Screen Studio-style editing, running on your Mac. No account, no subscription. Share links upload only to storage *you* own.

- **Five recording modes:** **Full Screen**, **Window**, **Area**, **Camera** (HD webcam + mic, no screen), and **Audio** (mic and/or Mac system audio saved as `.m4a`)
- **Hide while recording:** automatically exclude Notifications, Desktop icons, and chosen apps from Full Screen or Area recordings without closing them
- **Live drawing while recording:** pen, arrow, box, highlighter, and laser fade-out directly on screen from the floating control bar
- **Camera bubble** you can drag, resize (double-click) and hide (right-click). It appears in the video exactly as you see it
- **Mic + system audio**, mixed into a single track that plays correctly everywhere
- **Floating control bar** with timer, pause/resume, draw, stop and discard. It is never recorded
- **3-2-1 countdown**, **global hotkeys** (no Accessibility permission needed)
- **Library** with instant playback, **frame-accurate trim**, **Combine Clips** (stitch multiple recordings + sidecars), one-click **Copy Video**, reveal and delete
- **Editor** with live preview; every edit is non-destructive and saved per recording:
  - **Auto-zoom** on clicks (smooth ease, pans between nearby clicks), plus **manual zoom editing**: add, drag, resize, delete, and click the video to aim
  - **Backgrounds:** gradient/solid or custom image backdrop (with optional blur), padding, rounded corners, shadow
  - **Overlays:** add and drag timed **Box**, **Arrow**, **Text**, and **Blur / Redact** regions
  - **Smooth cursor:** record with the real pointer hidden, then Velo redraws a gliding, resizable cursor from the recorded path; **click highlights** work on any recording
  - **Captions:** on-device transcription (SpeechAnalyzer), burned-in captions, SRT/WebVTT/text export, clickable transcript
  - **Trim**, then one-pass **export** with progress
- **Ship with AI Agents & MCP (`velo-mcp`):** captures active app, window title, browser URL, clicks, spoken transcript, and click keyframe screenshots into one-click **Copy Agent Prompt**, plus a bundled stdio MCP server at `/Applications/Velo.app/Contents/MacOS/velo-mcp`
- **Share links** to your own S3-compatible storage (Cloudflare R2, AWS S3, Backblaze B2, MinIO…), optionally uploading an interactive HTML player page with clickable transcript next to your video. SigV4 signing is implemented natively and your secret stays in the Keychain
- **Automation:** `velo://record`, `velo://stop`, `velo://toggle`, `velo://pause`, `velo://library`, `velo://settings`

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
    Zoom/                ZoomPlanner/ZoomTimeline (click → camera path), ZoomTrackEditor (manual edits)
    Render/              Compositor (per-frame pipeline), RenderPipeline (preview/export),
                         CursorTrack (smoothed path), EditSettings (per-recording edit doc)
    Captions/            Transcript, CaptionBuilder, SubtitleFormatter, TranscriptionService
    Sharing/             StorageConfiguration, SigV4Signer, S3Uploader, ObjectKeyBuilder, SecretStore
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
- **Non-destructive editing.** Every recording has sidecars: `.velo.json` (clicks + cursor path), `.edit.json` (your edits), `.transcript.json`, `.share.json`. One `Compositor` renders cursor → click pulses → zoom → backdrop → captions per frame, and the same code drives the live preview and the export, so what you see is what you get.

## Roadmap

- Drawing/annotation while recording
