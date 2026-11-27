import type { PaperShaderVariant } from "@/components/shaders/paper-shader-stage";

export interface NavLink {
  label: string;
  href: string;
}

export interface ProductView {
  id: "studio" | "capture" | "mcp";
  label: string;
  title: string;
  description: string;
  points: [string, string, string];
  imageSrc: string;
  imageAlt: string;
  width: number;
  height: number;
}

export interface HeroShaderOption {
  id: Extract<
    PaperShaderVariant,
    "mesh-ocean" | "grain-ember" | "smoke-eclipse" | "warp-indigo" | "dither-mono"
  >;
  label: string;
  swatch: string;
}

export const VELO_LINKS = {
  github: "https://github.com/Jackpkn/velo",
  readme: "https://github.com/Jackpkn/velo#readme",
  rasterUi: "https://github.com/Jackpkn/raster-ui",
} as const;

export const NAV_LINKS: NavLink[] = [
  { label: "Studio", href: "#studio" },
  { label: "Features", href: "#features" },
  { label: "MCP", href: "#mcp" },
  { label: "Install", href: "#install" },
];

export const CORE_SPECS = [
  { value: "~1.6 MB", label: "Pure Swift binary" },
  { value: "0 deps", label: "Apple frameworks only" },
  { value: "0.0%", label: "Idle CPU load" },
  { value: "178", label: "Swift tests" },
] as const;

export const HERO_SHADERS: HeroShaderOption[] = [
  { id: "mesh-ocean", label: "Ocean Mesh", swatch: "#38bdf8" },
  { id: "grain-ember", label: "Ember Grain", swatch: "#f27c63" },
  { id: "smoke-eclipse", label: "Smoke Ring", swatch: "#a78bfa" },
  { id: "warp-indigo", label: "Indigo Warp", swatch: "#6366f1" },
  { id: "dither-mono", label: "Bayer 4×4", swatch: "#d4d4d8" },
];

export const PRODUCT_VIEWS: ProductView[] = [
  {
    id: "studio",
    label: "Studio Editor",
    title: "Non-destructive editing, auto-zoom & backdrops",
    description:
      "Your raw recording in ~/Movies/Velo stays untouched while cuts, click-driven zoom keyframes, captions, 3D tilt, and aspect ratios render live at 60 fps.",
    points: [
      "Multi-cut, drop silences & 2.5× auto-speed idle",
      "One-click 16:9, 9:16 auto-pan, 1:1 & 4:5 framing",
      "Export edited MP4, looping GIF, or copy to clipboard",
    ],
    imageSrc: "/images/editor-studio.png",
    imageAlt: "Velo Library and Non-Destructive Video Editor on macOS",
    width: 2560,
    height: 1600,
  },
  {
    id: "capture",
    label: "Capture & Draw",
    title: "Five capture modes with live desktop annotation",
    description:
      "Record full screen, a single window, custom area, camera, or audio. Draw live with Pen, Arrow, Box, Highlighter, or 3.5s Laser Fade while Velo hides its own controls and distracting apps.",
    points: [
      "Hide Notifications, Finder desktop icons & chosen apps",
      "Auto-frame face with Center Stage & Vision background blur",
      "Floating control bar & teleprompter never appear in video",
    ],
    imageSrc: "/images/recorder-and-drawing.png",
    imageAlt: "Velo Recorder window, auto-framed camera bubble, and live drawing tools",
    width: 2400,
    height: 1520,
  },
  {
    id: "mcp",
    label: "MCP & Sharing",
    title: "AI coding agent handoff & bring-your-own S3",
    description:
      "Expose recorded clicks, Accessibility UI labels, browser URLs, and transcripts via the bundled velo-mcp stdio server, or share directly to your own S3 bucket with a chaptered HTML player.",
    points: [
      "Built-in stdio MCP server for Claude Code, Cursor & Codex",
      "Native AWS SigV4 signing with macOS Keychain credentials",
      "Scriptable global hotkeys and velo:// URL deep links",
    ],
    imageSrc: "/images/agent-mcp-sharing.png",
    imageAlt: "Velo MCP server configuration and self-hosted S3 sharing preferences",
    width: 2400,
    height: 1280,
  },
];

export const SHORTCUT_KEYS = [
  { id: "rec", glyph: "⌥⇧R", action: "Start / Stop Recording" },
  { id: "pause", glyph: "⌥⇧P", action: "Pause / Resume" },
  { id: "mark", glyph: "⌘M", action: "Drop Chapter Bookmark" },
  { id: "undo", glyph: "⌘Z", action: "Undo Live Stroke" },
  { id: "esc", glyph: "Esc", action: "Exit Draw Mode" },
];

export const MCP_CONFIG_JSON = `{
  "mcpServers": {
    "velo": {
      "command": "/Applications/Velo.app/Contents/MacOS/velo-mcp"
    }
  }
}`;

export const MCP_TOOLS = [
  {
    shortLabel: "LIST",
    name: "list_recordings",
    detail: "Search recent recordings by title, active app, browser URL, or spoken text.",
  },
  {
    shortLabel: "CONTEXT",
    name: "get_recording_context",
    detail: "Inspect clicks, Accessibility UI element labels/roles, keystrokes, URLs, and transcript cues.",
  },
  {
    shortLabel: "PROMPT",
    name: "build_agent_prompt",
    detail: "Generate a structured Markdown brief alongside extracted JPEG click keyframes.",
  },
  {
    shortLabel: "SEARCH",
    name: "search_transcripts",
    detail: "Search across all on-device SpeechAnalyzer transcripts with exact timestamps.",
  },
] as const;

export const MCP_CONTEXT_ITEMS = [
  {
    label: "UI & Click Trace",
    detail: "Accessibility element titles, roles, coordinates, and keystrokes.",
  },
  {
    label: "App & Browser URLs",
    detail: "Active application windows and visited URLs tracked per click.",
  },
  {
    label: "Local Transcripts",
    detail: "Word-timed SpeechAnalyzer narration and chapter markers.",
  },
  {
    label: "Click Keyframes",
    detail: "Extracted JPEG screenshots captured at key interaction moments.",
  },
] as const;

export const STORAGE_PROVIDERS = [
  "Cloudflare R2",
  "AWS S3",
  "Backblaze B2",
  "MinIO",
] as const;

export const INSTALL_COMMANDS = `git clone https://github.com/Jackpkn/velo.git
cd velo
scripts/setup-signing.sh
scripts/build-app.sh --install`;
