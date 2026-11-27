import { ArrowUpRight } from "lucide-react";
import { PaperShaderStage } from "@/components/shaders/paper-shader-stage";
import { CopyButton } from "@/components/shared/copy-button";
import { INSTALL_COMMANDS, VELO_LINKS } from "@/data/velo";

export function InstallSection() {
  return (
    <section id="install" className="scroll-mt-16 py-24 sm:py-28">
      <div className="mx-auto max-w-6xl px-5 sm:px-8">
        <div className="relative isolate overflow-hidden rounded-3xl border border-hairline-strong bg-card p-6 sm:p-10 lg:p-12">
          {/* Visible Paper Shader GrainGradient backdrop (z-0 inside isolate) */}
          <div className="pointer-events-none absolute inset-0 z-0">
            <PaperShaderStage variant="install-grain" className="h-full w-full" />
            <div className="absolute inset-0 bg-gradient-to-r from-canvas/85 via-canvas/70 to-canvas/75" />
          </div>

          <div className="relative z-10 grid items-center gap-8 lg:grid-cols-12">
            <div className="min-w-0 space-y-3.5 lg:col-span-5">
              <h2 className="text-3xl font-semibold tracking-[-0.035em] text-ink sm:text-4xl">
                Build from source in 30 seconds.
              </h2>
              <p className="text-sm leading-relaxed text-ink-secondary/90">
                Requires macOS 15+ and Swift 6 (Xcode or Command Line Tools).
                Running{" "}
                <code className="font-mono text-ink">setup-signing.sh</code>{" "}
                once creates a consistent local certificate so macOS keeps
                Screen Recording and Camera permissions across rebuilds.
              </p>
              <div className="flex flex-wrap items-center gap-5 pt-1 font-mono text-xs">
                <a
                  href={VELO_LINKS.github}
                  target="_blank"
                  rel="noreferrer"
                  className="inline-flex items-center gap-1 text-ink transition-opacity hover:opacity-80"
                >
                  <span>Jackpkn/velo</span>
                  <ArrowUpRight className="size-3.5" aria-hidden="true" />
                </a>
                <a
                  href={VELO_LINKS.readme}
                  target="_blank"
                  rel="noreferrer"
                  className="inline-flex items-center gap-1 text-ink-secondary transition-colors hover:text-ink"
                >
                  <span>Full README</span>
                  <ArrowUpRight className="size-3.5" aria-hidden="true" />
                </a>
              </div>
            </div>

            <div className="min-w-0 rounded-2xl border border-white/15 bg-canvas/90 p-5 backdrop-blur-xl lg:col-span-7">
              <div className="mb-3 flex items-center justify-between border-b border-hairline pb-3">
                <span className="font-mono text-[11px] text-ink-muted">
                  zsh · installs /Applications/Velo.app + velo-mcp
                </span>
                <CopyButton
                  value={INSTALL_COMMANDS}
                  label="Copy"
                  tooltip="Copy build commands"
                />
              </div>
              <pre className="overflow-x-auto font-mono text-xs leading-6 text-ink-secondary">
                <code>{INSTALL_COMMANDS}</code>
              </pre>
              <div className="mt-3 border-t border-hairline pt-2.5 font-mono text-[11px] text-ink-muted">
                Launch with{" "}
                <code className="text-ink-secondary">
                  open /Applications/Velo.app
                </code>{" "}
                · Run 178 Swift tests with{" "}
                <code className="text-ink-secondary">scripts/test.sh</code>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
