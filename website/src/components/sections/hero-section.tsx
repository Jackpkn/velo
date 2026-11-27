"use client";

import { useState } from "react";
import { ArrowDown, ArrowUpRight, Sparkles } from "lucide-react";
import { PaperShaderStage } from "@/components/shaders/paper-shader-stage";
import { buttonVariants } from "@/components/ui/button";
import {
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from "@/components/ui/tooltip";
import {
  CORE_SPECS,
  HERO_SHADERS,
  VELO_LINKS,
  type HeroShaderOption,
} from "@/data/velo";
import { cn } from "@/lib/utils";

export function HeroSection() {
  const [shaderId, setShaderId] =
    useState<HeroShaderOption["id"]>("mesh-ocean");

  const activeShader =
    HERO_SHADERS.find((s) => s.id === shaderId) ?? HERO_SHADERS[0]!;

  return (
    <section
      id="top"
      className="relative isolate flex min-h-dvh flex-col justify-between overflow-hidden border-b border-hairline pt-14"
    >
      {/* Full-viewport Paper Shaders backdrop (z-0 inside isolate so it never hides behind bg-canvas) */}
      <div className="pointer-events-none absolute inset-0 z-0">
        <PaperShaderStage variant={shaderId} className="h-full w-full" />
        {/* Gentle contrast veil for crisp foreground typography + seamless bottom blend */}
        <div className="absolute inset-0 bg-[radial-gradient(ellipse_70%_58%_at_50%_46%,rgba(5,5,7,0.52)_0%,rgba(5,5,7,0.34)_62%,rgba(5,5,7,0.72)_100%)]" />
        <div className="absolute inset-x-0 bottom-0 h-52 bg-gradient-to-t from-canvas via-canvas/75 to-transparent" />
      </div>

      {/* Centered full-height hero stage */}
      <div className="relative z-10 mx-auto flex w-full max-w-5xl flex-1 flex-col items-center justify-center px-5 py-16 text-center sm:px-8">
        <div className="mb-7 inline-flex items-center gap-2 rounded-full border border-white/15 bg-black/45 px-3.5 py-1.5 font-mono text-[11px] text-ink-secondary backdrop-blur-xl">
          <span
            className="h-1.5 w-1.5 rounded-full bg-record shadow-[0_0_8px_#ff453a]"
            aria-hidden="true"
          />
          <span>macOS 15+ · Native Swift 6 · Zero Accounts</span>
        </div>

        <h1 className="max-w-4xl text-5xl font-semibold tracking-[-0.045em] text-ink sm:text-7xl lg:text-[5.25rem] lg:leading-[1.02]">
          Screen recording,{" "}
          <span className="font-serif font-normal italic tracking-[-0.015em] text-ink">
            rebuilt
          </span>{" "}
          for macOS.
        </h1>

        <p className="mt-6 max-w-xl text-base leading-relaxed text-ink-secondary sm:text-lg">
          Loom-fast capture, Screen Studio auto-zoom, live drawing, on-device
          captions,{" "}
          <code className="rounded bg-black/45 px-1.5 py-0.5 font-mono text-[0.88em] text-ink">
            velo-mcp
          </code>{" "}
          for AI agents, and S3 sharing—in a ~1.6 MB pure-Swift app.
        </p>

        <div className="mt-9 flex flex-wrap items-center justify-center gap-3">
          <a
            href="#install"
            className={cn(
              buttonVariants({ size: "lg" }),
              "h-11 rounded-full bg-ink px-6 text-sm font-medium text-canvas hover:bg-ink/90"
            )}
          >
            Build for macOS
          </a>

          <a
            href="#studio"
            className={cn(
              buttonVariants({ variant: "outline", size: "lg" }),
              "h-11 rounded-full border-white/20 bg-black/45 px-6 text-sm font-medium text-ink backdrop-blur-xl hover:bg-black/65"
            )}
          >
            <span>See Studio</span>
            <ArrowDown className="size-4 text-ink-secondary" aria-hidden="true" />
          </a>

          <a
            href={VELO_LINKS.github}
            target="_blank"
            rel="noreferrer"
            className={cn(
              buttonVariants({ variant: "ghost", size: "lg" }),
              "h-11 rounded-full px-4 text-sm text-ink-secondary hover:bg-black/35 hover:text-ink"
            )}
          >
            <span>GitHub</span>
            <ArrowUpRight className="size-4" aria-hidden="true" />
          </a>
        </div>

        {/* Live Hero Paper Shader Switcher */}
        <div
          role="radiogroup"
          aria-label="Live Hero Paper Shader"
          className="mt-10 inline-flex items-center gap-3 rounded-full border border-white/15 bg-black/50 px-3.5 py-2 backdrop-blur-xl"
        >
          <span className="inline-flex items-center gap-1.5 font-mono text-[11px] text-ink-secondary">
            <Sparkles className="size-3.5 text-ink" aria-hidden="true" />
            <span>{activeShader.label}</span>
          </span>

          <span className="h-3.5 w-px bg-white/15" aria-hidden="true" />

          <div className="flex items-center gap-2">
            {HERO_SHADERS.map((option) => {
              const selected = option.id === shaderId;
              return (
                <Tooltip key={option.id}>
                  <TooltipTrigger
                    render={
                      <button
                        type="button"
                        role="radio"
                        aria-checked={selected}
                        aria-label={`Switch hero shader to ${option.label}`}
                        onClick={() => setShaderId(option.id)}
                        className={cn(
                          "h-3.5 w-3.5 rounded-full transition-transform cursor-pointer",
                          selected
                            ? "scale-120 ring-2 ring-ink ring-offset-2 ring-offset-black/80"
                            : "opacity-70 hover:opacity-100"
                        )}
                        style={{ backgroundColor: option.swatch }}
                      />
                    }
                  />
                  <TooltipContent side="top" className="font-mono text-[11px]">
                    {option.label}
                  </TooltipContent>
                </Tooltip>
              );
            })}
          </div>
        </div>
      </div>

      {/* Bottom full-width telemetry bar pinned neatly inside the 100dvh hero */}
      <div className="relative z-10 border-t border-white/10 bg-canvas/55 backdrop-blur-md">
        <dl className="mx-auto grid max-w-6xl grid-cols-2 divide-x divide-white/10 px-5 sm:grid-cols-4 sm:px-8">
          {CORE_SPECS.map((spec) => (
            <div key={spec.label} className="px-4 py-4 text-center sm:py-5">
              <dt className="font-mono text-base font-semibold tracking-tight text-ink sm:text-lg">
                {spec.value}
              </dt>
              <dd className="mt-0.5 text-xs text-ink-muted">{spec.label}</dd>
            </div>
          ))}
        </dl>
      </div>
    </section>
  );
}
