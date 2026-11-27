"use client";

/**
 * Adapted from Jackpkn/raster-ui (`data-beam-hub.tsx`).
 * Pure SVG cubic-Bezier conduits streaming luminous data pulses through VeloCore.
 */

export interface DataBeamHubProps {
  hubLabel?: string;
  sources?: [string, string, string];
  targets?: [string, string];
  accentColor?: string;
  railColor?: string;
  backgroundColor?: string;
  speed?: number;
  paused?: boolean;
  className?: string;
}

export function DataBeamHub({
  hubLabel = "VELOCORE",
  sources = ["SCStream", "Camera", "Clicks"],
  targets = ["MP4 / GIF", "MCP / S3"],
  accentColor = "#38bdf8",
  railColor = "rgba(245, 245, 247, 0.14)",
  backgroundColor = "transparent",
  speed = 1,
  paused = false,
  className = "",
}: DataBeamHubProps) {
  const dur = Math.max(1.1, 2.8 / Math.max(0.4, speed));

  const paths = [
    { id: "in-0", d: "M 96 42 C 158 42, 158 100, 194 100", delay: "0s" },
    { id: "in-1", d: "M 96 100 L 194 100", delay: `${(dur * 0.32).toFixed(2)}s` },
    { id: "in-2", d: "M 96 158 C 158 158, 158 100, 194 100", delay: `${(dur * 0.64).toFixed(2)}s` },
    { id: "out-0", d: "M 266 100 C 306 100, 306 64, 364 64", delay: `${(dur * 0.18).toFixed(2)}s` },
    { id: "out-1", d: "M 266 100 C 306 100, 306 136, 364 136", delay: `${(dur * 0.52).toFixed(2)}s` },
  ];

  const sourceY = [42, 100, 158];
  const targetY = [64, 136];

  return (
    <div
      className={`relative flex items-center justify-center overflow-hidden ${className}`}
      style={{ backgroundColor }}
    >
      <style>{`
        @keyframes raster-beam-flow {
          from { stroke-dashoffset: 180; }
          to { stroke-dashoffset: -180; }
        }
        @media (prefers-reduced-motion: reduce) {
          .raster-beam-pulse { animation: none !important; stroke-dashoffset: 0 !important; }
        }
      `}</style>

      <svg
        viewBox="0 0 460 200"
        className="h-full w-full max-w-[520px]"
        role="img"
        aria-label="Velo zero-copy capture and compositor flow"
      >
        <defs>
          <filter id="velo-flow-glow" x="-20%" y="-20%" width="140%" height="140%">
            <feGaussianBlur stdDeviation="2.2" result="blur" />
            <feMerge>
              <feMergeNode in="blur" />
              <feMergeNode in="SourceGraphic" />
            </feMerge>
          </filter>
        </defs>

        {paths.map((p) => (
          <g key={p.id}>
            <path d={p.d} fill="none" stroke={railColor} strokeWidth="1.25" />
            <path
              d={p.d}
              fill="none"
              stroke={accentColor}
              strokeWidth="2.1"
              strokeLinecap="round"
              strokeDasharray="34 150"
              filter="url(#velo-flow-glow)"
              className="raster-beam-pulse"
              style={{
                animation: paused
                  ? "none"
                  : `raster-beam-flow ${dur.toFixed(2)}s linear ${p.delay} infinite`,
              }}
            />
          </g>
        ))}

        {sources.map((label, idx) => {
          const y = sourceY[idx]!;
          return (
            <g key={label}>
              <rect
                x="14"
                y={y - 15}
                width="82"
                height="30"
                rx="8"
                fill="#0d0d13"
                stroke="rgba(255, 255, 255, 0.16)"
                strokeWidth="1.1"
              />
              <circle cx="26" cy={y} r="2.2" fill={accentColor} />
              <text
                x="59"
                y={y + 3.5}
                textAnchor="middle"
                fill="#f5f5f7"
                fontSize="9.2"
                fontFamily="monospace"
              >
                {label}
              </text>
            </g>
          );
        })}

        <g>
          <circle cx="230" cy="100" r="38" fill={`${accentColor}16`} />
          <rect
            x="194"
            y="70"
            width="72"
            height="60"
            rx="14"
            fill="#0d0d14"
            stroke={accentColor}
            strokeWidth="1.4"
          />
          <rect
            x="201"
            y="77"
            width="58"
            height="46"
            rx="9"
            fill="#13131c"
            stroke="rgba(255, 255, 255, 0.14)"
            strokeWidth="1"
          />
          <text
            x="230"
            y="103.5"
            textAnchor="middle"
            fill="#f5f5f7"
            fontSize="9.2"
            fontWeight="600"
            fontFamily="monospace"
          >
            {hubLabel}
          </text>
        </g>

        {targets.map((label, idx) => {
          const y = targetY[idx]!;
          return (
            <g key={label}>
              <rect
                x="364"
                y={y - 15}
                width="82"
                height="30"
                rx="8"
                fill="#0d0d13"
                stroke="rgba(255, 255, 255, 0.16)"
                strokeWidth="1.1"
              />
              <circle cx="376" cy={y} r="2.2" fill="#e8795e" />
              <text
                x="410"
                y={y + 3.5}
                textAnchor="middle"
                fill="#f5f5f7"
                fontSize="9.2"
                fontFamily="monospace"
              >
                {label}
              </text>
            </g>
          );
        })}
      </svg>
    </div>
  );
}
