"use client";

import { useEffect, useRef, useState } from "react";
import {
  Dithering,
  GrainGradient,
  MeshGradient,
  SmokeRing,
  Warp,
} from "@paper-design/shaders-react";
import { useReducedMotion } from "@/hooks/use-reduced-motion";
import { cn } from "@/lib/utils";

export type PaperShaderVariant =
  | "mesh-ocean"
  | "grain-ember"
  | "smoke-eclipse"
  | "warp-indigo"
  | "dither-mono"
  | "install-grain"
  | "footer-horizon";

export interface PaperShaderStageProps {
  /** Curated dark-mode Paper Shader preset. */
  variant: PaperShaderVariant;
  /** Optional animation speed override. */
  speed?: number;
  /** Explicitly pause animation. */
  paused?: boolean;
  className?: string;
}

const FALLBACKS: Record<PaperShaderVariant, string> = {
  "mesh-ocean":
    "radial-gradient(ellipse 85% 65% at 50% 15%, rgba(29, 78, 216, 0.52), rgba(14, 165, 233, 0.24) 48%, #050507 85%)",
  "grain-ember":
    "radial-gradient(ellipse 80% 60% at 50% 20%, rgba(232, 121, 94, 0.45), rgba(126, 34, 206, 0.22) 52%, #050507 85%)",
  "smoke-eclipse":
    "radial-gradient(circle at 50% 45%, rgba(56, 189, 248, 0.34), rgba(99, 102, 241, 0.2) 48%, #050507 82%)",
  "warp-indigo":
    "radial-gradient(ellipse 80% 65% at 55% 25%, rgba(99, 102, 241, 0.48), rgba(14, 165, 233, 0.24) 52%, #050507 85%)",
  "dither-mono": "linear-gradient(180deg, #1b1b24 0%, #050507 85%)",
  "install-grain":
    "radial-gradient(ellipse 80% 70% at 50% 100%, rgba(56, 189, 248, 0.28), #07070c 78%)",
  "footer-horizon":
    "radial-gradient(ellipse 90% 65% at 50% 100%, rgba(29, 78, 216, 0.42), rgba(242, 124, 99, 0.16) 45%, #050507 82%)",
};

const FULL_SIZE_STYLE = { width: "100%", height: "100%" } as const;

/**
 * Viewport-aware, reduced-motion-safe wrapper for @paper-design/shaders-react.
 * Always mount inside an `isolate` parent with `z-0` (never negative z-index).
 */
export function PaperShaderStage({
  variant,
  speed,
  paused = false,
  className,
}: PaperShaderStageProps) {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const [isVisible, setIsVisible] = useState(true);
  const reducedMotion = useReducedMotion();

  useEffect(() => {
    const node = containerRef.current;
    if (!node) return;

    const observer = new IntersectionObserver(
      (entries) => {
        setIsVisible(Boolean(entries[0]?.isIntersecting));
      },
      { rootMargin: "160px 0px", threshold: 0.01 }
    );
    observer.observe(node);

    return () => observer.disconnect();
  }, []);

  const active = isVisible && !paused && !reducedMotion;

  return (
    <div
      ref={containerRef}
      aria-hidden="true"
      className={cn(
        "pointer-events-none relative h-full w-full overflow-hidden",
        className
      )}
      style={{ background: FALLBACKS[variant] }}
    >
      {variant === "mesh-ocean" ? (
        <MeshGradient
          colors={["#060b18", "#1d4ed8", "#0284c7", "#38bdf8", "#0f172a"]}
          distortion={0.75}
          swirl={0.55}
          grainMixer={0.18}
          grainOverlay={0.14}
          scale={1.1}
          speed={active ? (speed ?? 0.38) : 0}
          maxPixelCount={1440 * 900}
          style={FULL_SIZE_STYLE}
        />
      ) : null}

      {variant === "grain-ember" ? (
        <GrainGradient
          colorBack="#06060a"
          colors={["#f27c63", "#be123c", "#6d28d9", "#0f172a"]}
          shape="corners"
          softness={0.68}
          intensity={0.52}
          noise={0.34}
          scale={1.15}
          speed={active ? (speed ?? 0.36) : 0}
          maxPixelCount={1440 * 900}
          style={FULL_SIZE_STYLE}
        />
      ) : null}

      {variant === "smoke-eclipse" ? (
        <SmokeRing
          colorBack="#050508"
          colors={["#38bdf8", "#818cf8", "#f27c63"]}
          noiseScale={2.1}
          thickness={0.42}
          radius={0.36}
          innerShape={1.25}
          noiseIterations={5}
          scale={1.15}
          speed={active ? (speed ?? 0.45) : 0}
          maxPixelCount={1440 * 900}
          style={FULL_SIZE_STYLE}
        />
      ) : null}

      {variant === "warp-indigo" ? (
        <Warp
          colors={["#06060d", "#312e81", "#4f46e5", "#38bdf8"]}
          proportion={0.44}
          softness={0.92}
          distortion={0.36}
          swirl={0.82}
          swirlIterations={8}
          shape="checks"
          shapeScale={0.14}
          scale={1.1}
          speed={active ? (speed ?? 0.34) : 0}
          maxPixelCount={1440 * 900}
          style={FULL_SIZE_STYLE}
        />
      ) : null}

      {variant === "dither-mono" ? (
        <Dithering
          colorBack="#050507"
          colorFront="#d4d4d8"
          shape="warp"
          type="4x4"
          size={3}
          scale={1.18}
          speed={active ? (speed ?? 0.34) : 0}
          maxPixelCount={1440 * 900}
          style={FULL_SIZE_STYLE}
        />
      ) : null}

      {variant === "install-grain" ? (
        <GrainGradient
          colorBack="#07070c"
          colors={["#1e3a8a", "#0284c7", "#f27c63", "#090910"]}
          shape="wave"
          softness={0.72}
          intensity={0.46}
          noise={0.32}
          scale={1.12}
          speed={active ? (speed ?? 0.28) : 0}
          maxPixelCount={1440 * 900}
          style={FULL_SIZE_STYLE}
        />
      ) : null}

      {variant === "footer-horizon" ? (
        <MeshGradient
          colors={["#050507", "#0a1530", "#1d4ed8", "#f27c63", "#050507"]}
          distortion={0.62}
          swirl={0.4}
          grainMixer={0.22}
          grainOverlay={0.16}
          scale={1.25}
          offsetY={0.32}
          speed={active ? (speed ?? 0.24) : 0}
          maxPixelCount={1440 * 900}
          style={FULL_SIZE_STYLE}
        />
      ) : null}
    </div>
  );
}
