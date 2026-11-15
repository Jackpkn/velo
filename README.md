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
- **Floating Control Bar (Never Recorded):** Shows live duration timer, **Pause / Resume**, **Draw (`Pencil`)**, **Stop & Save**, and **Discard**. Velo keeps its own control bar and toolbars excluded from the ScreenCaptureKit stream.
- **Mixed Mic + System Audio:** Captures system audio and microphone to separate tracks on the fly and mixes them cleanly into a single AAC track on finalize so recordings play everywhere.

### 2. Live Drawing While Recording
Click the **Pencil** icon on the floating control bar (or **Toggle Draw on Screen** from the menu bar) during **Full Screen** or **Area** recordings to annotate right over your live desktop:
- **Tools:** Freehand **Pen**, **Arrow**, **Box**, and **Highlighter**
- **5 Color Swatches:** Red, Yellow, Blue, Green, White
- **Laser Fade Mode:** Toggle fading strokes (~3.5 s) for temporary pointing, or leave strokes pinned on screen
- **Quick Controls:** **Undo (`⌘Z`)**, **Clear**, or return to normal desktop interaction anytime via the **Cursor** pill, **`Esc`**, or **Right-Click** — while keeping all drawn strokes visible inside the video.

### 3. Smart Camera Bubble & Auto-Framing
- **Draggable Circular Bubble:** Move anywhere on screen, double-click (or right-click) to cycle **Small / Medium / Large**, or hide anytime.
- **Auto-Frame Face (`Auto-frame face` toggle):** Enabled by default and combines:
  - Hardware **Center Stage** + continuous autofocus/auto-exposure when supported by your camera, and
  - Smooth Vision face tracking inside the circular bubble so leaning down or shifting sideways keeps your face centered without exposing black edges.

### 4. Non-Destructive Video Studio & Export
Every recording saved to `~/Movies/Velo` keeps the original `.mp4` untouched alongside lightweight JSON sidecars (`.velo.json`, `.edit.json`, `.transcript.json`, `.share.json`).
- **Auto-Zoom & Manual Zoom Lane:** Automatically plans smooth zoom-and-pan segments around your clicks, or add, drag, resize, delete, and click-to-aim zoom segments directly on the timeline.
- **Custom Backdrops & Framing:** Choose gradient/solid presets or a custom image (with adjustable blur), padding, rounded corners, and drop shadow.
- **Timed Overlays:** Add draggable **Box**, **Arrow**, **Text** callout pills, and **Blur / Redact** boxes for sensitive data over specific time intervals.
- **Smooth Cursor & Click Highlights:** Record with the system cursor hidden (`Smooth cursor`) and let Velo redraw a scaled, smoothed cursor trajectory plus animated click rings in post.
- **On-Device Captions & Transcript:** Generate word-timed transcripts locally on macOS (`SpeechAnalyzer`), click any caption line to seek, burn captions into exported video, or export `.srt`, `.vtt`, and plain text.
- **Combine Clips & Frame-Accurate Trim:** Stitch multiple recordings (preserving click/transcript sidecars when compatible) via **Combine**, trim start/end points, then click **Export Edited** or **Copy Edited Video** to render your edits in one pass and copy straight to clipboard.

### 5. Ship with AI Agents (`Copy Agent Prompt` + `velo-mcp`)
Turn screen recordings of bugs, UI feedback, or walkthroughs directly into structured context for coding agents (Claude Code, Cursor, Codex, Antigravity):
- **Automatic Context Capture:** Logs mouse clicks, active app names, window titles, browser URLs, spoken transcripts, and click moment keyframe screenshots.
- **One-Click `Copy Agent Prompt`:** Copies a structured Markdown brief referencing the exact workflow, URLs, timestamps, transcript, and keyframes.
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
- **Interactive Share Pages:** Optionally upload a self-contained HTML player page with a clickable transcript alongside your video, and stop sharing / delete remote objects anytime from Velo.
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
    Agent/             Interaction/AgentPromptBuilder, KeyframeExtractor, VeloMCPServer
    Captions/          Transcript, CaptionBuilder, SubtitleFormatter, SpeechAnalyzer service
    Media/             CaptureWriter (VideoToolbox hardware encode), MediaProcessor (mixdown/trim/stitch)
    Render/            Compositor (blur -> annotations -> pulses -> cursor -> zoom -> backdrop -> captions),
                       RenderPipeline (live preview CIContext + single-pass export), EditSettings
    Sharing/           StorageConfiguration, Native SigV4Signer, S3Uploader, SharePageBuilder, SecretStore
    Zoom/              ZoomPlanner, ZoomTimeline, ZoomTrackEditor
  Velo/                macOS app (AppKit panels + SwiftUI views)
    App/               Entry point, AppDelegate, StatusBarController, URL schemes
    Camera/            CameraController (Center Stage + Vision face tracking), CameraBubbleController
    Capture/           ScreenCaptureKit SCStream filter & configuration
    Interaction/       Global click & cursor tracker, app/URL context monitor
    Library/           Library split view, AVPlayerView editor, timeline, trim, inspector, stitch sheet
    Recording/         RecordingCoordinator state machine & overlay window coordination
    Sharing/           Keychain-backed sharing settings UI
    UI/                Recorder window, countdown, area selector, live drawing overlay, control bar
  VeloMCP/             Stdio MCP server binary (`velo-mcp`)
Tests/
  VeloCoreTests/       169+ Swift Testing unit & hardware pipeline tests
```

### Real-Time Capture & Non-Destructive Pipeline

```text
SCStream ──video──▶ CaptureWriter (.mov, VideoToolbox HW encode) ──▶ MediaProcessor ──▶ .mp4 (video passthrough + AAC audio)
         ──audio──▶     │ pause-aware RecordingTimeline
ClickMonitor ───────────┴──▶ .velo.json (clicks, smooth cursor path, active app & browser URL context)
```

- **Zero-copy capture:** ScreenCaptureKit frames flow directly into VideoToolbox hardware encoding as IOSurfaces with separate audio tracks mixed quickly offline at stop time.
- **One shared compositor:** The exact same `Compositor` + `RenderPlan` pipeline drives both real-time editor preview and final MP4 export.
