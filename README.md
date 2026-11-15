# Velo

**Fast, private, native macOS screen recording, editing, AI agent handoff, and bring-your-own-storage sharing — with zero accounts, zero subscriptions, and zero third-party dependencies.**

Velo combines Loom-style instant recording, Screen Studio-style auto-zoom and backdrops, live on-screen drawing, on-device captions, and an MCP server for AI coding agents in a ~1.6 MB pure-Swift macOS app.

---

## Screenshots

### Capture, Auto-Frame Camera & Live Screen Drawing
![Recorder window, auto-framed camera bubble, live drawing tools, and floating control bar](docs/images/recorder-and-drawing.png)

### Library, Non-Destructive Editor & Export
![Velo Library and Editor with Ocean backdrop, zoom timeline, captions, and Inspector](docs/images/editor-studio.png)

### AI Agent Handoff (`velo-mcp`) & Self-Hosted S3 Sharing
![MCP server tools for AI coding agents and S3-compatible sharing settings](docs/images/agent-mcp-sharing.png)

---

## What Velo Can Do

### 1. Flexible Recording & Capture Controls
- **Five Capture Modes:**
  - **Full Screen (`Display`):** Capture an entire display at 30/60 fps with H.264 or HEVC hardware encoding.
  - **Window:** Capture a single application window cleanly, even when other windows overlap it.
  - **Area:** Drag to select any custom region on screen.
  - **Camera:** Full-frame HD webcam + microphone recording with hardware Center Stage & auto-focus.
  - **Audio:** Record microphone and/or Mac system audio directly to `.m4a`.
- **Clean Screen Hygiene (`Hide while recording`):** Automatically exclude Notifications, Finder desktop icons, and chosen distraction apps (e.g. Slack, Messages) from Full Screen and Area captures without closing them.
- **Recording Perimeter Indicator:** Subtle on-screen frame outlines the exact display, window, or area being captured while remaining invisible in the final video.
- **Floating Control Bar (Never Recorded):** Shows live duration timer, **Pause / Resume**, **Bookmark (`⌘M`)**, **Cut Last 10s**, **Draw (`Pencil`)**, **Stop & Save**, and **Discard**. Velo keeps its own control bar, teleprompter, and keystroke HUD cleanly separated from system UI chrome.
- **Speaker Teleprompter & Keystroke HUD:** Optional floating auto-scrolling script teleprompter (excluded from the recording) with adjustable WPM, plus a live keystroke/shortcut HUD pill.
- **Mixed Mic + System Audio:** Captures system audio and microphone to separate tracks on the fly and mixes them cleanly into a single AAC track on finalize so recordings play everywhere.

### 2. Live Drawing While Recording
Click the **Pencil** icon on the floating control bar (or **Toggle Draw on Screen** from the menu bar) during **Full Screen** or **Area** recordings to annotate right over your live desktop:
- **Tools:** Freehand **Pen**, **Arrow**, **Box**, and **Highlighter**
- **5 Color Swatches:** Red, Yellow, Blue, Green, White
- **Laser Fade Mode:** Toggle fading strokes (~3.5 s) for temporary pointing, or leave strokes pinned on screen
- **Quick Controls:** **Undo (`⌘Z`)**, **Clear**, or return to normal desktop interaction anytime via the **Cursor** pill, **`Esc`**, or **Right-Click** — while keeping all drawn strokes visible inside the video.

### 3. Smart Camera Bubble, Auto-Framing & Background Blur
- **Draggable Circular Bubble:** Move anywhere on screen, double-click (or right-click) to cycle **Small / Medium / Large**, right-click to toggle **Blur Background**, or hide anytime.
- **Auto-Frame Face (`Auto-frame face` toggle):** Enabled by default and combines:
  - Hardware **Center Stage** + continuous autofocus/auto-exposure when supported by your camera, and
  - Smooth Vision face tracking inside the circular bubble so leaning down or shifting sideways keeps your face centered without exposing black edges.
- **Real-Time Person Segmentation Blur (`Blur camera background`):** Uses Vision person segmentation (`VNGeneratePersonSegmentationRequest`) to softly blur out your room behind the webcam.
- **Editable Camera Track (`Editable camera track`):** Records your webcam to a synchronized `.cam.mp4` sidecar instead of burning it permanently into the screen capture — reposition (corners), switch to Split Screen, resize, or hide your camera after recording.

### 4. Non-Destructive Video Studio & Export
Every recording saved to `~/Movies/Velo` keeps the original `.mp4` untouched alongside lightweight JSON/media sidecars (`.velo.json`, `.edit.json`, `.transcript.json`, `.share.json`, `.cam.mp4`).
- **Multi-Cut, Silence Removal & Text-Based Editing:** Add multiple non-destructive cut ranges anywhere in the timeline, cut single spoken phrases directly from transcript cues, run **Drop Silences** (transcript or audio waveform RMS detection), or click **Auto-Speed Idle** (`2.5×`) + global playback speed presets.
- **Auto-Zoom & Manual Zoom Lane:** Automatically plans smooth zoom-and-pan segments around your clicks, or add, drag, resize, delete, and click-to-aim zoom segments directly on the timeline.
- **Social Aspect Ratios, 3D Perspective Tilt & Framing:** Reframe recordings in one click to **Original**, **16:9**, **9:16** (vertical with auto-pan following clicks/cursor), **1:1**, or **4:5**, pick gradient/solid/custom-image backdrops, and toggle **3D Tilt** perspective styling.
- **Timed Overlays & One-Click Auto-Blur Secrets (`Auto-Blur Secrets & PII`):** Add draggable **Box**, **Arrow**, **Text** callout pills, and **Blur / Redact** boxes, or scan video frames with on-device Vision OCR to auto-redact API keys, JWTs, `.env` secrets, private keys, and email addresses.
- **Smooth Cursor, Motion Blur & Keystroke HUD:** Record with the system cursor hidden (`Smooth cursor`), add velocity-scaled **Cursor motion blur**, animate click rings, and toggle **Show keystrokes HUD** in post.
- **Audio Enhancement:** Built-in **Voice isolation** (Accelerate DSP high-pass + soft noise gate), **Normalize loudness**, and **Auto-duck system audio** around speech.
- **On-Device Captions, Chapters & Smart Titles:** Generate word-timed transcripts locally on macOS (`SpeechAnalyzer`), mark or auto-generate **Chapters**, run **Suggest Title**, burn captions into exported video, or export `.srt`, `.vtt`, and plain text.
- **One-Click Animated GIF & Edited MP4 Export:** Export optimized looping animated **GIF** clips (`Export GIF`), stitch clips via **Combine**, trim start/end points, or **Export Edited** / **Copy Edited Video** straight to the clipboard.

### 5. Ship with AI Agents (`Copy Agent Prompt` + `velo-mcp`)
Turn screen recordings of bugs, UI feedback, or walkthroughs directly into structured context for coding agents (Claude Code, Cursor, Codex, Antigravity):
- **Automatic Context Capture:** Logs mouse clicks, clicked Accessibility UI element labels/roles (`captureUIElements`), recorded keystrokes/shortcuts, active app names, window titles, browser URLs, chapters, spoken transcripts, and click moment keyframe screenshots.
- **One-Click `Copy Agent Prompt`:** Copies a structured Markdown brief with auto-suggested title, chapters, workflow steps, UI labels, URLs, timestamps, transcript, and keyframes.
- **Built-in Stdio MCP Server (`velo-mcp`):** Add to any MCP-compatible client:
  ```json
  {
    "mcpServers": {
      "velo": {
        "command": "/Applications/Velo.app/Contents/MacOS/velo-mcp"
      }
    }
  }
  ```
  Exposed MCP tools:
  - `list_recordings` — Search/list recent recordings with metadata, transcripts, and visited apps/URLs
  - `get_recording_context` — Inspect clicks, visited apps/URLs, and full timestamped transcript cues
  - `build_agent_prompt` — Build a Markdown prompt + extract JPEG click keyframes (`extractKeyframes`, `maxKeyframes`)
  - `search_transcripts` — Search across all spoken transcripts with matching timestamps

### 6. Self-Hosted S3 Sharing & Automation
- **Bring Your Own Bucket:** Upload directly to **Cloudflare R2**, **AWS S3**, **Backblaze B2**, **MinIO**, or any S3-compatible endpoint. AWS SigV4 signing is implemented natively with no SDK dependencies, and secret access keys live in the **macOS Keychain**.
- **Interactive Share Pages:** Optionally upload a self-contained HTML player page with clickable chapters and a clickable transcript alongside your video, and stop sharing / delete remote objects anytime from Velo.
- **Global Shortcuts & URL Schemes:**

| Shortcut / URL | Action |
|---|---|
| `⌥⇧R` | Start / stop recording (cancels during countdown) |
| `⌥⇧P` | Pause / resume recording |
| `⌘Z` / `Esc` | Undo stroke / exit Draw Mode (or right-click / Cursor pill) |
| `velo://record` | Start recording |
| `velo://stop` | Stop and save current recording |
| `velo://toggle` | Toggle start/stop recording |
| `velo://pause` | Pause or resume recording |
| `velo://library` | Open Velo Library & Editor |
| `velo://settings` | Open Velo Settings |

---

## Requirements

- **macOS 15 or later** (Apple Silicon or Intel)
- **Swift 6 toolchain:** Xcode **or** Command Line Tools (`xcode-select --install`)
- **Zero third-party dependencies** — built purely on Apple system frameworks (`ScreenCaptureKit`, `AVFoundation`, `CoreImage`, `Vision`, `Speech`, `Security`, `SwiftUI`, `AppKit`)

## Build, Install & Test

```sh
scripts/setup-signing.sh        # One-time: creates a local code-signing identity
scripts/build-app.sh --install  # Builds release binaries, signs bundle, copies to /Applications/Velo.app
open /Applications/Velo.app

scripts/test.sh                 # Runs VeloCore unit + media pipeline tests
```

On first launch, grant **Screen & System Audio Recording**, **Camera**, and **Microphone** permissions when macOS prompts, then quit and reopen Velo once if macOS requests a restart for Screen Recording.

> **Why run `scripts/setup-signing.sh` first?**
> macOS binds TCC privacy permissions to an app's code signature. Using a consistent local signing certificate keeps permissions intact across rebuilds. Always launch `/Applications/Velo.app`.

---

## Architecture Overview

```text
Sources/
  VeloCore/            Pure, UI-free domain + media framework (tested by VeloCoreTests)
    Agent/             AgentPromptBuilder, KeyframeExtractor, SecretPatternDetector, RecordingTitleGenerator, VeloMCPServer
    Captions/          Transcript, CaptionBuilder, SubtitleFormatter, SpeechAnalyzer service
    Media/             CaptureWriter (VideoToolbox HW encode), MediaProcessor (mixdown/trim/stitch), AudioEnhancer
    Render/            Compositor (blur -> annotations -> pulses -> cursor -> zoom -> camera -> tilt -> backdrop -> keystrokes -> captions),
                       RenderPipeline (AVVideoCompositing + preview CIContext + edited export), EditTimelinePlanner, GIFExporter, EditSettings
    Sharing/           StorageConfiguration, Native SigV4Signer, S3Uploader, SharePageBuilder, SecretStore
    Zoom/              ZoomPlanner, ZoomTimeline, ZoomTrackEditor
  Velo/                macOS app (AppKit panels + SwiftUI views)
    App/               Entry point, AppDelegate, StatusBarController, URL schemes
    Camera/            CameraController (Center Stage, Vision face framing & person segmentation blur), CameraBubbleController
    Capture/           ScreenCaptureKit SCStream filter & configuration
    Interaction/       Global click/cursor/keystroke/AXUIElement trackers, app/URL context monitor
    Library/           Library split view, editor, multi-cut/zoom/chapter timeline, PII OCR scanner, inspector, stitch sheet
    Recording/         RecordingCoordinator state machine, .cam.mp4 sidecar sync & overlay window coordination
    Sharing/           Keychain-backed sharing settings UI
    UI/                Recorder window, countdown, area selector, live drawing, keystroke HUD, teleprompter, control bar
  VeloMCP/             Stdio MCP server binary (`velo-mcp`)
Tests/
  VeloCoreTests/       178 Swift Testing unit & media pipeline tests across 28 suites
```

### Real-Time Capture & Non-Destructive Pipeline

```text
SCStream ──video──▶ CaptureWriter (.mov, VideoToolbox HW encode) ──▶ MediaProcessor ──▶ .mp4 (video passthrough + AAC audio)
         ──audio──▶     │ pause-aware RecordingTimeline
ClickMonitor ───────────┴──▶ .velo.json (clicks, smooth cursor path, active app & browser URL context)
```

- **Zero-copy capture:** ScreenCaptureKit frames flow directly into VideoToolbox hardware encoding as IOSurfaces with separate audio tracks mixed quickly offline at stop time.
- **One shared compositor:** The exact same `Compositor` + `RenderPlan` pipeline drives both real-time editor preview and final MP4 export.
