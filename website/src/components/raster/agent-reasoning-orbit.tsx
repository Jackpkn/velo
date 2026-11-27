"use client";

/**
 * Adapted from Jackpkn/raster-ui (`agent-reasoning-orbit.tsx`).
 * Interactive SVG orbit showing velo-mcp dispatching tool calls to coding agents.
 */

import { useEffect, useState } from "react";
import { useReducedMotion } from "@/hooks/use-reduced-motion";

export interface AgentReasoningOrbitProps {
  agentLabel?: string;
  tools?: string[];
  activeIndex?: number;
  onSelectIndex?: (index: number) => void;
  accentColor?: string;
  backgroundColor?: string;
  speed?: number;
  paused?: boolean;
  className?: string;
}

const DEFAULT_TOOLS = ["LIST", "CONTEXT", "PROMPT", "SEARCH"];

export function AgentReasoningOrbit({
  agentLabel = "velo-mcp",
  tools = DEFAULT_TOOLS,
  activeIndex,
  onSelectIndex,
  accentColor = "#e8795e",
  backgroundColor = "transparent",
  speed = 0.85,
  paused = false,
  className = "",
}: AgentReasoningOrbitProps) {
  const safeTools = tools.length >= 3 ? tools.slice(0, 6) : DEFAULT_TOOLS;
  const reducedMotion = useReducedMotion();
  const [internalIdx, setInternalIdx] = useState(0);
  const currentIdx = activeIndex ?? internalIdx;

  useEffect(() => {
    if (activeIndex !== undefined || reducedMotion || paused) return;

    const ms = Math.max(700, Math.round(1700 / Math.max(0.4, speed)));
    const id = window.setInterval(() => {
      setInternalIdx((prev) => (prev + 1) % safeTools.length);
    }, ms);
    return () => window.clearInterval(id);
  }, [activeIndex, safeTools.length, speed, paused, reducedMotion]);

  const cx = 210;
  const cy = 105;
  const rx = 136;
  const ry = 66;

  return (
    <div
      className={`relative flex items-center justify-center overflow-hidden ${className}`}
      style={{ backgroundColor }}
    >
      <svg
        viewBox="0 0 420 210"
        className="h-full w-full max-w-[490px]"
        role="img"
        aria-label="velo-mcp tool orbit"
      >
        <ellipse
          cx={cx}
          cy={cy}
          rx={rx}
          ry={ry}
          fill="none"
          stroke="rgba(255, 255, 255, 0.1)"
          strokeDasharray="4 5"
          strokeWidth="1"
        />

        {safeTools.map((label, idx) => {
          const angle = -Math.PI / 2 + (idx / safeTools.length) * Math.PI * 2;
          const nx = cx + Math.cos(angle) * rx;
          const ny = cy + Math.sin(angle) * ry;
          const isActive = idx === currentIdx;

          return (
            <g
              key={label}
              onClick={() => {
                setInternalIdx(idx);
                onSelectIndex?.(idx);
              }}
              className="cursor-pointer"
            >
              <line
                x1={cx}
                y1={cy}
                x2={nx}
                y2={ny}
                stroke={isActive ? accentColor : "rgba(255, 255, 255, 0.13)"}
                strokeWidth={isActive ? 1.8 : 1}
              />
              {isActive ? (
                <circle
                  cx={cx + (nx - cx) * 0.56}
                  cy={cy + (ny - cy) * 0.56}
                  r="3.2"
                  fill="#f5f5f7"
                  stroke={accentColor}
                  strokeWidth="1.6"
                />
              ) : null}
              <rect
                x={nx - 38}
                y={ny - 14}
                width="76"
                height="28"
                rx="8"
                fill={isActive ? "#171117" : "#0c0c11"}
                stroke={isActive ? accentColor : "rgba(255, 255, 255, 0.18)"}
                strokeWidth={isActive ? 1.4 : 1}
              />
              <text
                x={nx}
                y={ny + 3.5}
                textAnchor="middle"
                fill={isActive ? "#f5f5f7" : "#86868b"}
                fontSize="9.5"
                fontFamily="monospace"
              >
                {label}
              </text>
            </g>
          );
        })}

        <circle cx={cx} cy={cy} r="36" fill={`${accentColor}16`} />
        <circle
          cx={cx}
          cy={cy}
          r="28"
          fill="#0c0c12"
          stroke={accentColor}
          strokeWidth="1.5"
        />
        <text
          x={cx}
          y={cy + 3.5}
          textAnchor="middle"
          fill="#f5f5f7"
          fontSize="9.2"
          fontWeight="600"
          fontFamily="monospace"
        >
          {agentLabel}
        </text>
      </svg>
    </div>
  );
}
