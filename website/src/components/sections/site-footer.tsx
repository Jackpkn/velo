import { MagneticWaveWordmark } from "@/components/raster/magnetic-wave-wordmark";
import { PaperShaderStage } from "@/components/shaders/paper-shader-stage";
import { NAV_LINKS, VELO_LINKS } from "@/data/velo";

export function SiteFooter() {
  return (
    <footer className="relative isolate overflow-hidden border-t border-hairline bg-canvas px-5 pt-14 pb-8 sm:px-8">
      {/* Bottom-rising Paper Shader horizon behind the wordmark */}
      <div className="pointer-events-none absolute inset-0 z-0">
        <PaperShaderStage
          variant="footer-horizon"
          className="h-full w-full opacity-80"
        />
        <div className="absolute inset-0 bg-gradient-to-b from-canvas via-canvas/72 to-transparent" />
      </div>

      <div className="relative z-10 mx-auto max-w-6xl space-y-8">
        <div className="flex flex-col justify-between gap-4 border-b border-white/10 pb-8 sm:flex-row sm:items-center">
          <div className="flex items-center gap-2.5">
            <span
              className="h-2 w-2 rounded-full bg-record shadow-[0_0_8px_#ff453a]"
              aria-hidden="true"
            />
            <span className="font-mono text-xs font-medium text-ink">
              Velo · Native Swift macOS Screen Recorder
            </span>
          </div>

          <div className="flex flex-wrap items-center gap-x-6 gap-y-2 text-xs text-ink-secondary">
            {NAV_LINKS.map((item) => (
              <a
                key={item.href}
                href={item.href}
                className="transition-colors hover:text-ink"
              >
                {item.label}
              </a>
            ))}
            <a
              href={VELO_LINKS.github}
              target="_blank"
              rel="noreferrer"
              className="transition-colors hover:text-ink"
            >
              GitHub
            </a>
            <a
              href={VELO_LINKS.readme}
              target="_blank"
              rel="noreferrer"
              className="transition-colors hover:text-ink"
            >
              Docs
            </a>
            <a
              href={VELO_LINKS.issues}
              target="_blank"
              rel="noreferrer"
              className="transition-colors hover:text-ink"
            >
              Issues
            </a>
          </div>
        </div>

        <MagneticWaveWordmark text="velo" scanlines={false} liftPx={16} />
      </div>
    </footer>
  );
}
