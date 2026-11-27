"use client";

/**
 * Sourced from Jackpkn/raster-ui (`spotlight-bento-card.tsx`).
 * Cursor-tracking obsidian spotlight card revealing an architectural 14px dot lattice.
 */

import { useState, type ReactNode } from "react";

export interface SpotlightBentoCardProps {
  glowRgb?: string;
  radiusPx?: number;
  backgroundColor?: string;
  children?: ReactNode;
  className?: string;
}

export function SpotlightBentoCard({
  glowRgb = "56, 189, 248",
  radiusPx = 280,
  backgroundColor = "#09090d",
  children,
  className = "",
}: SpotlightBentoCardProps) {
  const [pos, setPos] = useState({ x: 180, y: 110, active: false });

  return (
    <div
      onPointerMove={(e) => {
        const rect = e.currentTarget.getBoundingClientRect();
        setPos({
          x: e.clientX - rect.left,
          y: e.clientY - rect.top,
          active: true,
        });
      }}
      onPointerLeave={() => setPos((p) => ({ ...p, active: false }))}
      className={`relative min-w-0 overflow-hidden rounded-2xl border border-white/10 p-6 ${className}`}
      style={{
        backgroundColor,
        boxShadow: "inset 0 1px 0 rgba(255,255,255,0.06)",
      }}
    >
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 transition-opacity duration-300"
        style={{
          opacity: pos.active ? 1 : 0.2,
          backgroundImage:
            "radial-gradient(rgba(255,255,255,0.2) 1px, transparent 1px)",
          backgroundSize: "14px 14px",
          WebkitMaskImage: `radial-gradient(${radiusPx}px circle at ${pos.x}px ${pos.y}px, black 0%, transparent 72%)`,
          maskImage: `radial-gradient(${radiusPx}px circle at ${pos.x}px ${pos.y}px, black 0%, transparent 72%)`,
        }}
      />

      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 transition-opacity duration-300"
        style={{
          opacity: pos.active ? 1 : 0.25,
          background: `radial-gradient(${radiusPx}px circle at ${pos.x}px ${pos.y}px, rgba(${glowRgb}, 0.13), transparent 68%)`,
        }}
      />

      <div className="relative z-10 h-full">{children}</div>
    </div>
  );
}
