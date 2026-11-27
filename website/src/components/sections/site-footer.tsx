import { MagneticWaveWordmark } from "@/components/raster/magnetic-wave-wordmark";
import { VELO_LINKS } from "@/data/velo";

export function SiteFooter() {
  return (
    <footer className="border-t border-hairline bg-canvas px-5 pt-10 pb-6 sm:px-8">
      <div className="mx-auto max-w-5xl space-y-6">
        <div className="flex flex-wrap items-center justify-between gap-4 text-xs text-ink-muted">
          <span className="font-mono">
            Velo · Pure Swift macOS screen recorder
          </span>
          <div className="flex items-center gap-5">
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
              href={VELO_LINKS.rasterUi}
              target="_blank"
              rel="noreferrer"
              className="transition-colors hover:text-ink"
            >
              Raster UI
            </a>
          </div>
        </div>

        <MagneticWaveWordmark text="velo" scanlines liftPx={16} />
      </div>
    </footer>
  );
}
