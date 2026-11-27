"use client";

import { useState } from "react";
import { AgentReasoningOrbit } from "@/components/raster/agent-reasoning-orbit";
import { BorderBeamCard } from "@/components/raster/border-beam-card";
import { CopyButton } from "@/components/shared/copy-button";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { MCP_CONFIG_JSON, MCP_CONTEXT_ITEMS, MCP_TOOLS } from "@/data/velo";
import { cn } from "@/lib/utils";

export function McpSection() {
  const [activeIdx, setActiveIdx] = useState(0);
  const activeTool = MCP_TOOLS[activeIdx] ?? MCP_TOOLS[0]!;

  return (
    <section
      id="mcp"
      className="relative isolate scroll-mt-16 overflow-hidden border-b border-hairline bg-[#08090e] py-24 sm:py-28"
    >
      {/* Subtle tonal ember/cobalt ambient top wash */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 top-0 z-0 h-[380px] bg-[radial-gradient(ellipse_60%_50%_at_50%_0%,rgba(242,124,99,0.08),transparent_72%)]"
      />

      <div className="relative z-10 mx-auto max-w-6xl space-y-12 px-5 sm:px-8">
        <div className="max-w-2xl space-y-2.5">
          <h2 className="text-3xl font-semibold tracking-[-0.035em] text-ink sm:text-4xl">
            Hand the whole trace to your coding agent.
          </h2>
          <p className="text-sm leading-relaxed text-ink-muted sm:text-[15px]">
            Record a bug or UI walkthrough once. Velo logs Accessibility UI
            clicks, browser URLs, spoken transcripts, and click keyframes, ready
            via one-click Copy Agent Prompt or the bundled{" "}
            <code className="font-mono text-ink-secondary">velo-mcp</code> stdio
            server.
          </p>
        </div>

        <div className="grid grid-cols-1 items-stretch gap-5 lg:grid-cols-2">
          {/* Left: Interactive Tool Orbit */}
          <BorderBeamCard
            accentColor="#f27c63"
            secondaryColor="#38bdf8"
            durationSec={10}
            className="h-full"
            innerClassName="flex h-full flex-col justify-between gap-4 p-6"
          >
            <div className="flex items-center justify-between gap-3">
              <span className="font-mono text-xs font-medium text-ink">
                velo-mcp · 4 exposed tools
              </span>
              <span className="font-mono text-[11px] text-ink-muted">
                Click any node
              </span>
            </div>

            <AgentReasoningOrbit
              agentLabel="velo-mcp"
              tools={MCP_TOOLS.map((t) => t.shortLabel)}
              activeIndex={activeIdx}
              onSelectIndex={setActiveIdx}
              accentColor="#f27c63"
              className="h-[220px] w-full shrink-0 rounded-xl border border-hairline bg-[#060609]"
            />

            <div className="grid grid-cols-2 gap-2">
              {MCP_TOOLS.map((tool, idx) => {
                const selected = idx === activeIdx;
                return (
                  <button
                    key={tool.name}
                    type="button"
                    onClick={() => setActiveIdx(idx)}
                    className={cn(
                      "truncate rounded-lg border px-3 py-2 text-left font-mono text-[11.5px] transition-colors cursor-pointer",
                      selected
                        ? "border-white/25 bg-subtle text-ink"
                        : "border-hairline bg-[#060609] text-ink-muted hover:text-ink-secondary"
                    )}
                  >
                    {tool.name}
                  </button>
                );
              })}
            </div>

            <div className="rounded-xl border border-hairline bg-[#060609] px-4 py-3">
              <code className="block font-mono text-xs font-medium text-ink">
                {activeTool.name}
              </code>
              <p className="mt-1 text-xs leading-relaxed text-ink-muted">
                {activeTool.detail}
              </p>
            </div>
          </BorderBeamCard>

          {/* Right: Clean Tabbed MCP Config + Context Summary */}
          <div className="flex h-full min-w-0 flex-col justify-between rounded-2xl border border-hairline bg-card/90 p-6">
            <Tabs defaultValue="config" className="flex h-full flex-col gap-5">
              <div className="flex items-center justify-between gap-3">
                <TabsList className="h-9 rounded-full border border-hairline bg-elevated p-1">
                  <TabsTrigger
                    value="config"
                    className="rounded-full px-3.5 font-mono text-[11px] text-ink-muted data-active:bg-subtle data-active:text-ink cursor-pointer"
                  >
                    mcp.json
                  </TabsTrigger>
                  <TabsTrigger
                    value="context"
                    className="rounded-full px-3.5 font-mono text-[11px] text-ink-muted data-active:bg-subtle data-active:text-ink cursor-pointer"
                  >
                    Captured Context
                  </TabsTrigger>
                </TabsList>

                <CopyButton
                  value={MCP_CONFIG_JSON}
                  label="Copy JSON"
                  tooltip="Copy velo-mcp server config"
                />
              </div>

              <TabsContent
                value="config"
                className="flex flex-1 flex-col justify-between gap-5"
              >
                <div className="space-y-3">
                  <pre className="overflow-x-auto rounded-xl border border-hairline bg-[#060609] p-4 font-mono text-[11.5px] leading-relaxed text-ink-secondary">
                    <code>{MCP_CONFIG_JSON}</code>
                  </pre>
                  <p className="text-xs leading-relaxed text-ink-muted">
                    Works with Claude Code, Cursor, Codex, and Antigravity. The{" "}
                    <code className="font-mono text-ink-secondary">
                      velo-mcp
                    </code>{" "}
                    binary ships inside{" "}
                    <code className="font-mono text-ink-secondary">
                      /Applications/Velo.app
                    </code>
                    . No background server or cloud token needed.
                  </p>
                </div>

                <dl className="divide-y divide-hairline border-t border-hairline">
                  {MCP_CONTEXT_ITEMS.map((item) => (
                    <div
                      key={item.label}
                      className="grid gap-1 py-2.5 sm:grid-cols-[138px_1fr] sm:gap-3"
                    >
                      <dt className="font-mono text-[11.5px] font-medium text-ink">
                        {item.label}
                      </dt>
                      <dd className="text-xs text-ink-muted">{item.detail}</dd>
                    </div>
                  ))}
                </dl>
              </TabsContent>

              <TabsContent
                value="context"
                className="flex flex-1 flex-col gap-3"
              >
                <p className="text-xs leading-relaxed text-ink-muted">
                  Every time you record, Velo stores a lightweight{" "}
                  <code className="font-mono text-ink-secondary">
                    .velo.json
                  </code>{" "}
                  and{" "}
                  <code className="font-mono text-ink-secondary">
                    .transcript.json
                  </code>{" "}
                  sidecar alongside your MP4 so coding agents can inspect the
                  exact sequence of events without guessing.
                </p>
                <dl className="divide-y divide-hairline rounded-xl border border-hairline bg-[#060609] px-4">
                  {MCP_CONTEXT_ITEMS.map((item) => (
                    <div key={item.label} className="space-y-1 py-3.5">
                      <dt className="font-mono text-xs font-medium text-ink">
                        {item.label}
                      </dt>
                      <dd className="text-xs leading-relaxed text-ink-muted">
                        {item.detail}
                      </dd>
                    </div>
                  ))}
                </dl>
              </TabsContent>
            </Tabs>
          </div>
        </div>
      </div>
    </section>
  );
}
