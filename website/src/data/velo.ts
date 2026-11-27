import type { PaperShaderVariant } from "@/components/shaders/paper-shader-stage";

export interface NavLink {
  label: string;
  href: string;
}

export interface HeroShaderOption {
  id: Extract<
    PaperShaderVariant,
    "mesh-ocean" | "grain-ember" | "smoke-eclipse" | "warp-indigo" | "dither-mono"
  >;
  label: string;
  swatch: string;
}

export interface StudioClip {
  id: string;
  fileName: string;
  title: string;
  duration: string;
  size: string;
  route: string;
  badge: string;
  metricA: { label: string; value: string; delta: string };
  metricB: { label: string; value: string; delta: string };
  metricC: { label: string; value: string; delta: string };
  endpoint: string;
  status: string;
  caption: string;
  zoomCount: number;
  clickCount: number;
  bars: number[];
}

export const VELO_LINKS = {
  github: "https://github.com/Jackpkn/velo",
  readme: "https://github.com/Jackpkn/velo#readme",
  issues: "https://github.com/Jackpkn/velo/issues",
} as const;

export const NAV_LINKS: NavLink[] = [
  { label: "Studio", href: "#studio" },
  { label: "Features", href: "#features" },
  { label: "MCP", href: "#mcp" },
  { label: "Install", href: "#install" },
];

export const HERO_SHADERS: HeroShaderOption[] = [
  { id: "mesh-ocean", label: "Ocean Mesh", swatch: "#38bdf8" },
  { id: "grain-ember", label: "Ember Grain", swatch: "#f27c63" },
  { id: "smoke-eclipse", label: "Smoke Ring", swatch: "#a78bfa" },
  { id: "warp-indigo", label: "Indigo Warp", swatch: "#6366f1" },
  { id: "dither-mono", label: "Bayer 4×4", swatch: "#d4d4d8" },
];

export const STUDIO_CLIPS: StudioClip[] = [
  {
    id: "tour",
    fileName: "Product Tour.mp4",
    title: "Product Tour",
    duration: "0:42",
    size: "48.2 MB",
    route: "acme-app.dev / analytics",
    badge: "v2.4 Live",
    metricA: { label: "Conversion", value: "38.4%", delta: "+6.2%" },
    metricB: { label: "API Latency", value: "42 ms", delta: "-18 ms" },
    metricC: { label: "Active Seats", value: "1,420", delta: "+94" },
    endpoint: "POST /v1/checkout/confirm",
    status: "200 OK",
    caption: "Now click Confirm to verify the 42 ms response time",
    zoomCount: 2,
    clickCount: 7,
    bars: [44, 62, 54, 78, 66, 92, 84],
  },
  {
    id: "bugfix",
    fileName: "Checkout Bug Fix.mp4",
    title: "Checkout Bug Fix",
    duration: "0:29",
    size: "29.1 MB",
    route: "localhost:3000 / checkout",
    badge: "Staging",
    metricA: { label: "Retry Rate", value: "14.2%", delta: "+9.1%" },
    metricB: { label: "Timeout p95", value: "4.8 s", delta: "+3.9 s" },
    metricC: { label: "Failed Jobs", value: "19", delta: "+12" },
    endpoint: "POST /v1/payments/intent",
    status: "504 GATEWAY",
    caption: "Notice the retry button stays locked until a hard reload",
    zoomCount: 3,
    clickCount: 11,
    bars: [30, 38, 42, 88, 96, 60, 48],
  },
  {
    id: "critique",
    fileName: "Design Critique.mp4",
    title: "Design Critique",
    duration: "1:18",
    size: "61.8 MB",
    route: "figma.com / velo-studio",
    badge: "Review",
    metricA: { label: "Frame Pace", value: "60 fps", delta: "0 drops" },
    metricB: { label: "Bundle", value: "1.6 MB", delta: "Swift 6" },
    metricC: { label: "Idle RAM", value: "30 MB", delta: "-78%" },
    endpoint: "RENDER /compositor/export",
    status: "READY",
    caption: "Let's tighten the padding around the floating toolbar here",
    zoomCount: 2,
    clickCount: 5,
    bars: [68, 74, 72, 80, 86, 90, 94],
  },
];

export const SAMPLE_AGENT_PROMPT = `# Velo Agent Brief: Product Tour (0:42)
- Active URL: https://acme-app.dev/analytics
- Clicked UI: AXButton "Active Seats (1,420)", AXButton "Confirm"
- Transcript [0:18]: "Now click Confirm to verify the 42 ms response time"
- Keyframes: 2 JPEG click moments attached via velo-mcp`;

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
    detail:
      "Search recent recordings by title, active app, browser URL, or spoken text.",
  },
  {
    shortLabel: "CONTEXT",
    name: "get_recording_context",
    detail:
      "Inspect clicks, Accessibility UI element labels/roles, keystrokes, URLs, and transcript cues.",
  },
  {
    shortLabel: "PROMPT",
    name: "build_agent_prompt",
    detail:
      "Generate a structured Markdown brief alongside extracted JPEG click keyframes.",
  },
  {
    shortLabel: "SEARCH",
    name: "search_transcripts",
    detail:
      "Search across all on-device SpeechAnalyzer transcripts with exact timestamps.",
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
