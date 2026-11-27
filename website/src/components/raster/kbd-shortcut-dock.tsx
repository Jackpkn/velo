"use client";

/**
 * Adapted from Jackpkn/raster-ui (`kbd-shortcut-dock.tsx`).
 * Tactile 3D sculpted obsidian keycaps with live command readout.
 */

import { useState } from "react";

export interface ShortcutKeySpec {
  id: string;
  glyph: string;
  action: string;
}

export interface KbdShortcutDockProps {
  keys: ShortcutKeySpec[];
  accentColor?: string;
  className?: string;
}

export function KbdShortcutDock({
  keys,
  accentColor = "#e8795e",
  className = "",
}: KbdShortcutDockProps) {
  const [activeId, setActiveId] = useState<string>(keys[0]?.id ?? "");
  const activeSpec = keys.find((k) => k.id === activeId) ?? keys[0];

  return (
    <div className={`flex flex-col items-center gap-4 ${className}`}>
      <div className="flex flex-wrap items-center justify-center gap-2.5">
        {keys.map((item) => {
          const pressed = item.id === activeId;
          return (
            <button
              key={item.id}
              type="button"
              onClick={() => setActiveId(item.id)}
              aria-pressed={pressed}
              className="flex h-11 min-w-12 items-center justify-center rounded-xl border px-3 font-mono text-xs font-semibold cursor-pointer transition-all duration-150"
              style={{
                backgroundColor: pressed ? "#151119" : "#0c0c11",
                borderColor: pressed
                  ? accentColor
                  : "rgba(255, 255, 255, 0.14)",
                color: pressed ? accentColor : "#e5e5ea",
                transform: pressed ? "translateY(2px)" : "translateY(0)",
                boxShadow: pressed
                  ? `inset 0 1px 0 rgba(255,255,255,0.12), 0 1px 0 0 #050507, 0 0 18px -6px ${accentColor}`
                  : "inset 0 1px 0 rgba(255,255,255,0.14), 0 4px 0 0 #040407, 0 10px 18px -10px rgba(0,0,0,0.9)",
              }}
            >
              {item.glyph}
            </button>
          );
        })}
      </div>

      {activeSpec ? (
        <div className="inline-flex items-center gap-2 rounded-full border border-white/10 bg-white/[0.03] px-3.5 py-1 font-mono text-[11px] text-ink-secondary">
          <span
            className="h-1.5 w-1.5 rounded-full"
            style={{ backgroundColor: accentColor }}
            aria-hidden="true"
          />
          <span>
            {activeSpec.glyph} · {activeSpec.action}
          </span>
        </div>
      ) : null}
    </div>
  );
}
