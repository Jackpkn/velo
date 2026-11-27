"use client";

/**
 * Sourced from Jackpkn/raster-ui (`border-beam-card.tsx`).
 * Pure CSS orbital luminous arc tracing continuously around an obsidian hairline card.
 */

import type { ReactNode } from "react";

export interface BorderBeamCardProps {
  accentColor?: string;
  secondaryColor?: string;
  durationSec?: number;
  backgroundColor?: string;
  paused?: boolean;
  children?: ReactNode;
  className?: string;
  innerClassName?: string;
}

export function BorderBeamCard({
  accentColor = "#38bdf8",
  secondaryColor = "#f5f5f7",
  durationSec = 9,
  backgroundColor = "#09090d",
  paused = false,
  children,
  className = "",
  innerClassName = "p-6",
}: BorderBeamCardProps) {
  return (
    <div
      className={`relative min-w-0 overflow-hidden rounded-2xl p-[1px] ${className}`}
      style={{ backgroundColor: "rgba(255, 255, 255, 0.09)" }}
    >
      <style>{`
        @keyframes raster-beam-orbit {
          0% { offset-distance: 0%; }
          100% { offset-distance: 100%; }
        }
        @media (prefers-reduced-motion: reduce) {
          .raster-beam-arc { animation: none !important; opacity: 0.45; }
        }
      `}</style>

      <div
        aria-hidden="true"
        className="raster-beam-arc pointer-events-none absolute top-0 left-0 h-16 w-40 blur-[2px]"
        style={{
          offsetPath: "rect(0 auto auto 0 round 1rem)",
          background: `linear-gradient(90deg, transparent 0%, ${accentColor} 52%, ${secondaryColor} 82%, transparent 100%)`,
          animation: paused
            ? "none"
            : `raster-beam-orbit ${durationSec}s linear infinite`,
        }}
      />

      <div
        className={`relative z-10 h-full w-full rounded-[15px] ${innerClassName}`}
        style={{
          backgroundColor,
          boxShadow: "inset 0 1px 0 rgba(255, 255, 255, 0.07)",
        }}
      >
        {children}
      </div>
    </div>
  );
}
