"use client";

import { useState } from "react";
import {
  Camera,
  Check,
  Download,
  Film,
  MousePointer2,
  PenTool,
  Play,
  Sparkles,
  Subtitles,
} from "lucide-react";
import { PaperShaderStage } from "@/components/shaders/paper-shader-stage";
import { CopyButton } from "@/components/shared/copy-button";
import {
  HERO_SHADERS,
  SAMPLE_AGENT_PROMPT,
  STUDIO_CLIPS,
  type HeroShaderOption,
} from "@/data/velo";
import { cn } from "@/lib/utils";

type AspectRatio = "16:9" | "9:16" | "1:1";

const ASPECT_OPTIONS: AspectRatio[] = ["16:9", "9:16", "1:1"];

interface InspectorSwitchProps {
  label: string;
  checked: boolean;
  onChange: (next: boolean) => void;
}

function InspectorSwitch({ label, checked, onChange }: InspectorSwitchProps) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      onClick={() => onChange(!checked)}
      className="flex w-full items-center justify-between gap-3 py-1 text-left cursor-pointer"
    >
      <span className="text-xs text-ink-secondary">{label}</span>
      <span
        aria-hidden="true"
        className={cn(
          "relative inline-flex h-4.5 w-8 shrink-0 items-center rounded-full transition-colors",
          checked ? "bg-[#3b82f6]" : "bg-white/15"
        )}
      >
        <span
          className={cn(
            "inline-block h-3.5 w-3.5 rounded-full bg-white shadow-sm transition-transform",
            checked ? "translate-x-4" : "translate-x-0.5"
          )}
        />
      </span>
    </button>
  );
}

export function StudioShowcaseSection() {
  const [clipId, setClipId] = useState(STUDIO_CLIPS[0]!.id);
  const [shaderId, setShaderId] =
    useState<HeroShaderOption["id"]>("mesh-ocean");
  const [autoZoom, setAutoZoom] = useState(true);
  const [tilt3d, setTilt3d] = useState(false);
  const [cameraBubble, setCameraBubble] = useState(true);
  const [liveDraw, setLiveDraw] = useState(false);
  const [captions, setCaptions] = useState(true);
  const [aspect, setAspect] = useState<AspectRatio>("16:9");
  const [activeZoomBlock, setActiveZoomBlock] = useState<0 | 1>(0);

  const clip =
    STUDIO_CLIPS.find((c) => c.id === clipId) ?? STUDIO_CLIPS[0]!;

  return (
    <section
      id="studio"
      className="relative isolate scroll-mt-16 overflow-hidden border-b border-hairline bg-[#08080d] py-24 sm:py-28"
    >
      {/* Subtle tonal top radial spotlight to separate section from matte #050507 */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 top-0 z-0 h-[440px] bg-[radial-gradient(ellipse_65%_55%_at_50%_0%,rgba(56,189,248,0.09),transparent_72%)]"
      />

      <div className="relative z-10 mx-auto max-w-6xl space-y-10 px-5 sm:px-8">
        <div className="flex flex-col justify-between gap-4 md:flex-row md:items-end">
          <div className="max-w-2xl space-y-2.5">
            <h2 className="text-3xl font-semibold tracking-[-0.035em] text-ink sm:text-4xl">
              Try Velo&apos;s Studio right here.
            </h2>
            <p className="text-sm leading-relaxed text-ink-muted sm:text-[15px]">
              Switch clips, toggle Auto-Zoom, 3D Tilt, Live Drawing, Captions,
              or change the live Paper Shader backdrop inside the canvas. Every
              edit in Velo stays non-destructive at 60 fps.
            </p>
          </div>

          <div className="flex items-center gap-2 font-mono text-[11px] text-ink-muted">
            <span className="h-1.5 w-1.5 rounded-full bg-emerald-400" />
            <span>Interactive preview · 60 fps compositor</span>
          </div>
        </div>

        {/* Native macOS Velo Studio Window */}
        <div className="overflow-hidden rounded-2xl border border-white/14 bg-[#0d0e14] shadow-[0_40px_120px_-28px_rgba(0,0,0,0.95)]">
          {/* macOS Titlebar */}
          <div className="flex items-center justify-between border-b border-white/10 bg-[#14151d] px-4 py-2.5">
            <div className="flex items-center gap-2" aria-hidden="true">
              <span className="h-3 w-3 rounded-full bg-[#ff5f56]" />
              <span className="h-3 w-3 rounded-full bg-[#ffbd2e]" />
              <span className="h-3 w-3 rounded-full bg-[#27c93f]" />
            </div>
            <span className="font-mono text-[11px] font-medium text-ink-secondary">
              Velo Library &amp; Studio
            </span>
            <div className="hidden items-center gap-2 sm:flex">
              <CopyButton
                value={SAMPLE_AGENT_PROMPT}
                label="Copy Agent Prompt"
                tooltip="Copy structured Markdown brief"
                className="h-7 rounded-md border-white/12 bg-white/[0.05] text-[11px]"
              />
            </div>
          </div>

          {/* 3-Pane Studio Workspace */}
          <div className="grid grid-cols-1 lg:grid-cols-[210px_minmax(0,1fr)_248px]">
            {/* Left Pane: Recordings Library */}
            <aside className="border-b border-white/10 bg-[#101118] p-3 lg:border-r lg:border-b-0">
              <div className="mb-2.5 flex items-center justify-between px-1.5">
                <span className="text-xs font-semibold text-ink">
                  Recordings
                </span>
                <span className="rounded border border-white/10 bg-white/[0.04] px-1.5 py-0.5 font-mono text-[10px] text-ink-muted">
                  ~/Movies/Velo
                </span>
              </div>

              <div className="grid grid-cols-1 gap-1.5 sm:grid-cols-3 lg:grid-cols-1">
                {STUDIO_CLIPS.map((item) => {
                  const selected = item.id === clip.id;
                  return (
                    <button
                      key={item.id}
                      type="button"
                      onClick={() => setClipId(item.id)}
                      className={cn(
                        "flex items-center gap-2.5 rounded-xl border px-2.5 py-2 text-left transition-colors cursor-pointer",
                        selected
                          ? "border-[#3b82f6]/50 bg-[#1a2742]/65 text-ink"
                          : "border-transparent bg-white/[0.02] text-ink-muted hover:bg-white/[0.05] hover:text-ink-secondary"
                      )}
                    >
                      <span
                        className={cn(
                          "flex h-7 w-7 shrink-0 items-center justify-center rounded-lg border",
                          selected
                            ? "border-[#38bdf8]/40 bg-[#0d182d] text-[#38bdf8]"
                            : "border-white/10 bg-[#151722] text-ink-muted"
                        )}
                      >
                        <Film className="size-3.5" aria-hidden="true" />
                      </span>
                      <span className="min-w-0">
                        <span className="block truncate text-xs font-medium text-ink">
                          {item.fileName}
                        </span>
                        <span className="block font-mono text-[10px] text-ink-muted">
                          {item.duration} · {item.size}
                        </span>
                      </span>
                    </button>
                  );
                })}
              </div>

              <div className="mt-4 hidden space-y-2 border-t border-white/8 pt-3 lg:block">
                <div className="px-1 font-mono text-[10px] uppercase tracking-[0.12em] text-ink-muted">
                  Sidecars Preserved
                </div>
                {[".mp4 (untouched)", ".velo.json", ".edit.json", ".transcript.json"].map(
                  (file) => (
                    <div
                      key={file}
                      className="flex items-center gap-1.5 px-1 font-mono text-[10.5px] text-ink-muted"
                    >
                      <Check
                        className="size-3 text-emerald-400"
                        aria-hidden="true"
                      />
                      <span>{file}</span>
                    </div>
                  )
                )}
              </div>
            </aside>

            {/* Center Pane: Live Paper-Shader Framed Video Canvas + Timeline */}
            <div className="flex min-w-0 flex-col justify-between bg-[#0b0c11] p-4 sm:p-5">
              {/* Top info strip */}
              <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
                <div>
                  <div className="text-sm font-semibold text-ink">
                    {clip.title}
                  </div>
                  <div className="font-mono text-[11px] text-ink-muted">
                    {clip.duration} · {clip.size} · {aspect} · 60 fps preview
                  </div>
                </div>

                <div className="flex items-center gap-1 rounded-lg border border-white/10 bg-[#13141d] p-0.5">
                  {ASPECT_OPTIONS.map((ratio) => (
                    <button
                      key={ratio}
                      type="button"
                      onClick={() => setAspect(ratio)}
                      className={cn(
                        "rounded-md px-2 py-1 font-mono text-[10.5px] transition-colors cursor-pointer",
                        aspect === ratio
                          ? "bg-white/14 text-ink"
                          : "text-ink-muted hover:text-ink-secondary"
                      )}
                    >
                      {ratio}
                    </button>
                  ))}
                </div>
              </div>

              {/* LIVE PAPER SHADER VIDEO CANVAS */}
              <div className="relative isolate flex min-h-[340px] flex-1 items-center justify-center overflow-hidden rounded-xl border border-white/12 p-5 sm:min-h-[385px] sm:p-7">
                <div className="pointer-events-none absolute inset-0 z-0">
                  <PaperShaderStage
                    variant={shaderId}
                    className="h-full w-full"
                  />
                </div>

                {/* Framed Recorded Desktop Window (responds live to Auto-Zoom, 3D Tilt, Aspect, Live Draw, Camera) */}
                <div
                  className={cn(
                    "relative z-10 w-full transition-all duration-500 ease-[cubic-bezier(0.22,1,0.36,1)]",
                    aspect === "16:9" && "max-w-[560px]",
                    aspect === "1:1" && "max-w-[390px]",
                    aspect === "9:16" && "max-w-[270px]"
                  )}
                  style={{
                    transform: [
                      tilt3d
                        ? "perspective(1100px) rotateX(6deg) rotateY(-8deg)"
                        : "perspective(1100px) rotateX(0deg) rotateY(0deg)",
                      autoZoom
                        ? activeZoomBlock === 0
                          ? "scale(1.07) translate(-1.5%, -1%)"
                          : "scale(1.1) translate(2%, -2%)"
                        : "scale(1)",
                    ].join(" "),
                  }}
                >
                  <div className="relative overflow-hidden rounded-xl border border-white/18 bg-[#0f1119]/95 p-4 shadow-[0_28px_70px_-14px_rgba(0,0,0,0.88)] backdrop-blur-md">
                    {/* Recorded App Browser Bar */}
                    <div className="mb-3 flex items-center justify-between gap-2 border-b border-white/8 pb-2.5">
                      <div className="flex items-center gap-2">
                        <span className="h-2 w-2 rounded-full bg-[#38bdf8]" />
                        <span className="truncate font-mono text-[11px] text-ink-secondary">
                          {clip.route}
                        </span>
                      </div>
                      <span className="shrink-0 rounded-full border border-emerald-400/25 bg-emerald-400/10 px-2 py-0.5 font-mono text-[10px] text-emerald-400">
                        {clip.badge}
                      </span>
                    </div>

                    {/* Recorded App Metrics Grid */}
                    <div
                      className={cn(
                        "grid gap-2",
                        aspect === "9:16" ? "grid-cols-1" : "grid-cols-3"
                      )}
                    >
                      {[clip.metricA, clip.metricB, clip.metricC].map(
                        (metric, idx) => {
                          const isZoomTarget =
                            autoZoom &&
                            ((activeZoomBlock === 0 && idx === 2) ||
                              (activeZoomBlock === 1 && idx === 1));
                          return (
                            <div
                              key={metric.label}
                              className={cn(
                                "relative rounded-lg border bg-[#141724]/90 p-2.5 transition-colors",
                                isZoomTarget
                                  ? "border-[#38bdf8]/70 bg-[#172136]/95"
                                  : "border-white/8"
                              )}
                            >
                              <div className="text-[10px] text-ink-muted">
                                {metric.label}
                              </div>
                              <div className="mt-0.5 font-mono text-sm font-semibold text-ink">
                                {metric.value}
                              </div>
                              <div className="font-mono text-[10px] text-emerald-400">
                                {metric.delta}
                              </div>

                              {/* Animated Click Ring & Smooth Cursor */}
                              {isZoomTarget ? (
                                <span
                                  aria-hidden="true"
                                  className="pointer-events-none absolute right-2 top-2 flex h-7 w-7 items-center justify-center rounded-full border border-[#38bdf8] bg-[#38bdf8]/20 shadow-[0_0_16px_rgba(56,189,248,0.6)]"
                                >
                                  <MousePointer2 className="size-3.5 fill-white text-white" />
                                </span>
                              ) : null}

                              {/* Live Drawing Red Annotation Box */}
                              {liveDraw && idx === 1 ? (
                                <span
                                  aria-hidden="true"
                                  className="pointer-events-none absolute -inset-1 rounded-lg border-2 border-[#ff453a] shadow-[0_0_14px_rgba(255,69,58,0.45)]"
                                />
                              ) : null}
                            </div>
                          );
                        }
                      )}
                    </div>

                    {/* Recorded App Throughput Bars */}
                    <div className="mt-3 rounded-lg border border-white/8 bg-[#121520] p-3">
                      <div className="mb-2 flex items-center justify-between text-[10px] text-ink-muted">
                        <span>Deployment Throughput</span>
                        <span className="font-mono">Last 7 days</span>
                      </div>
                      <div className="flex h-16 items-end gap-1.5">
                        {clip.bars.map((heightPct, i) => (
                          <div
                            key={i}
                            className="flex-1 rounded-t-md bg-gradient-to-t from-[#1d4ed8] to-[#38bdf8] transition-all duration-300"
                            style={{ height: `${heightPct}%` }}
                          />
                        ))}
                      </div>
                    </div>

                    {/* Recorded Endpoint Footer */}
                    <div className="mt-2.5 flex items-center justify-between rounded-md bg-black/35 px-2.5 py-1.5 font-mono text-[10px]">
                      <span className="truncate text-ink-secondary">
                        {clip.endpoint}
                      </span>
                      <span className="shrink-0 text-emerald-400">
                        {clip.status}
                      </span>
                    </div>

                    {/* Live Drawing Yellow Arrow SVG Overlay */}
                    {liveDraw ? (
                      <svg
                        viewBox="0 0 200 100"
                        aria-hidden="true"
                        className="pointer-events-none absolute top-4 right-8 z-20 h-16 w-28 drop-shadow-[0_2px_8px_rgba(0,0,0,0.7)]"
                      >
                        <path
                          d="M 170 12 L 84 62"
                          stroke="#ffd60a"
                          strokeWidth="4.5"
                          strokeLinecap="round"
                        />
                        <path
                          d="M 96 42 L 80 64 L 106 66"
                          fill="none"
                          stroke="#ffd60a"
                          strokeWidth="4.5"
                          strokeLinecap="round"
                          strokeLinejoin="round"
                        />
                      </svg>
                    ) : null}
                  </div>

                  {/* Auto-Framed Camera Bubble */}
                  {cameraBubble ? (
                    <div
                      aria-label="Auto-frame camera bubble"
                      className="absolute -bottom-3 -left-3 z-20 flex h-13 w-13 items-center justify-center rounded-full border-2 border-white/85 bg-gradient-to-b from-[#1e293b] to-[#0f172a] shadow-[0_12px_28px_rgba(0,0,0,0.85)]"
                    >
                      <Camera
                        className="size-5 text-[#38bdf8]"
                        aria-hidden="true"
                      />
                    </div>
                  ) : null}
                </div>

                {/* On-Device Burned-in Caption Pill */}
                {captions ? (
                  <div className="pointer-events-none absolute inset-x-4 bottom-3 z-20 flex justify-center">
                    <div className="rounded-lg border border-white/12 bg-black/82 px-3.5 py-1.5 text-center text-xs font-medium text-ink shadow-lg backdrop-blur-md">
                      {clip.caption}
                    </div>
                  </div>
                ) : null}
              </div>

              {/* Interactive Timeline (Zoom Lane + Trim Bar) */}
              <div className="mt-3.5 space-y-2 border-t border-white/8 pt-3">
                <div className="flex items-center justify-between font-mono text-[10.5px] text-ink-muted">
                  <span className="inline-flex items-center gap-1.5 text-ink-secondary">
                    <Play className="size-3 fill-current" aria-hidden="true" />
                    <span>0:18 / {clip.duration}</span>
                  </span>
                  <span>
                    {autoZoom
                      ? `${clip.zoomCount} auto-zooms · ${clip.clickCount} clicks`
                      : "Auto-zoom paused"}
                  </span>
                </div>

                {/* Zoom Lane */}
                <div className="grid grid-cols-[44px_1fr] items-center gap-2">
                  <span className="font-mono text-[9.5px] uppercase tracking-wider text-ink-muted">
                    Zoom
                  </span>
                  <div className="relative flex h-6 items-center gap-3 rounded-md border border-white/8 bg-[#12131c] px-4">
                    <button
                      type="button"
                      onClick={() => {
                        setAutoZoom(true);
                        setActiveZoomBlock(0);
                      }}
                      className={cn(
                        "h-4.5 w-[34%] rounded font-mono text-[10px] font-medium transition-colors cursor-pointer",
                        autoZoom && activeZoomBlock === 0
                          ? "bg-[#3b82f6] text-white"
                          : "bg-[#1f3b6d] text-ink-secondary hover:bg-[#2a5091]"
                      )}
                    >
                      2.0×
                    </button>
                    <button
                      type="button"
                      onClick={() => {
                        setAutoZoom(true);
                        setActiveZoomBlock(1);
                      }}
                      className={cn(
                        "h-4.5 w-[28%] rounded font-mono text-[10px] font-medium transition-colors cursor-pointer",
                        autoZoom && activeZoomBlock === 1
                          ? "bg-[#3b82f6] text-white"
                          : "bg-[#1f3b6d] text-ink-secondary hover:bg-[#2a5091]"
                      )}
                    >
                      2.0×
                    </button>
                  </div>
                </div>

                {/* Trim Lane */}
                <div className="grid grid-cols-[44px_1fr] items-center gap-2">
                  <span className="font-mono text-[9.5px] uppercase tracking-wider text-ink-muted">
                    Trim
                  </span>
                  <div className="flex h-5 items-center rounded-md border border-white/8 bg-[#12131c] px-2">
                    <div className="h-3.5 w-full rounded border border-[#f5c542]/85 bg-[#f5c542]/12" />
                  </div>
                </div>
              </div>
            </div>

            {/* Right Pane: Live Inspector Controls */}
            <aside className="flex flex-col justify-between gap-4 border-t border-white/10 bg-[#101118] p-4 lg:border-t-0 lg:border-l">
              <div className="space-y-4">
                {/* Background Paper Shader Picker */}
                <div className="space-y-2 rounded-xl border border-white/8 bg-white/[0.025] p-3">
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-semibold text-ink">
                      Backdrop Shader
                    </span>
                    <Sparkles
                      className="size-3.5 text-[#38bdf8]"
                      aria-hidden="true"
                    />
                  </div>
                  <div className="flex items-center gap-2 pt-0.5">
                    {HERO_SHADERS.map((option) => {
                      const selected = option.id === shaderId;
                      return (
                        <button
                          key={option.id}
                          type="button"
                          aria-label={`Set studio backdrop to ${option.label}`}
                          onClick={() => setShaderId(option.id)}
                          className={cn(
                            "h-5 w-5 rounded-full transition-transform cursor-pointer",
                            selected
                              ? "scale-110 ring-2 ring-white ring-offset-2 ring-offset-[#101118]"
                              : "opacity-70 hover:opacity-100"
                          )}
                          style={{ backgroundColor: option.swatch }}
                        />
                      );
                    })}
                  </div>
                </div>

                {/* Interactive Studio Toggles */}
                <div className="space-y-1.5 rounded-xl border border-white/8 bg-white/[0.025] p-3">
                  <div className="pb-1 text-xs font-semibold text-ink">
                    Framing &amp; Motion
                  </div>
                  <InspectorSwitch
                    label="Auto-zoom on clicks"
                    checked={autoZoom}
                    onChange={setAutoZoom}
                  />
                  <InspectorSwitch
                    label="3D perspective tilt"
                    checked={tilt3d}
                    onChange={setTilt3d}
                  />
                  <InspectorSwitch
                    label="Auto-frame camera"
                    checked={cameraBubble}
                    onChange={setCameraBubble}
                  />
                </div>

                {/* Live Overlays & Captions */}
                <div className="space-y-1.5 rounded-xl border border-white/8 bg-white/[0.025] p-3">
                  <div className="flex items-center justify-between pb-1">
                    <span className="text-xs font-semibold text-ink">
                      Overlays &amp; Captions
                    </span>
                    <div className="flex items-center gap-1.5 text-ink-muted">
                      <PenTool className="size-3" aria-hidden="true" />
                      <Subtitles className="size-3" aria-hidden="true" />
                    </div>
                  </div>
                  <InspectorSwitch
                    label="Live desktop drawing"
                    checked={liveDraw}
                    onChange={setLiveDraw}
                  />
                  <InspectorSwitch
                    label="Burn local captions"
                    checked={captions}
                    onChange={setCaptions}
                  />
                </div>
              </div>

              <a
                href="#install"
                className="inline-flex h-9 w-full items-center justify-center gap-2 rounded-lg bg-[#3b82f6] px-4 text-xs font-semibold text-white transition-opacity hover:opacity-90"
              >
                <Download className="size-3.5" aria-hidden="true" />
                <span>Build Velo for macOS</span>
              </a>
            </aside>
          </div>
        </div>
      </div>
    </section>
  );
}
