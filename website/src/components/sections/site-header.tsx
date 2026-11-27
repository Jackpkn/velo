import { ArrowUpRight } from "lucide-react";
import { buttonVariants } from "@/components/ui/button";
import { NAV_LINKS, VELO_LINKS } from "@/data/velo";
import { cn } from "@/lib/utils";

export function SiteHeader() {
  return (
    <header className="fixed inset-x-0 top-0 z-50 border-b border-white/10 bg-canvas/55 backdrop-blur-xl">
      <div className="mx-auto flex h-14 max-w-6xl items-center justify-between px-5 sm:px-8">
        <a
          href="#top"
          className="inline-flex items-center gap-2 text-sm font-semibold tracking-tight text-ink"
        >
          <span
            className="h-2 w-2 rounded-full bg-record shadow-[0_0_10px_#ff453a]"
            aria-hidden="true"
          />
          <span>Velo</span>
        </a>

        <nav
          aria-label="Primary"
          className="hidden items-center gap-7 text-[13px] text-ink-secondary/80 sm:flex"
        >
          {NAV_LINKS.map((item) => (
            <a
              key={item.href}
              href={item.href}
              className="transition-colors hover:text-ink"
            >
              {item.label}
            </a>
          ))}
        </nav>

        <div className="flex items-center gap-2">
          <a
            href={VELO_LINKS.github}
            target="_blank"
            rel="noreferrer"
            className="inline-flex items-center gap-1 rounded-full px-3 py-1.5 text-[13px] text-ink-secondary/85 transition-colors hover:text-ink"
          >
            <span>GitHub</span>
            <ArrowUpRight className="size-3.5" aria-hidden="true" />
          </a>

          <a
            href="#install"
            className={cn(
              buttonVariants({ size: "sm" }),
              "h-8 rounded-full bg-ink px-3.5 text-xs font-medium text-canvas hover:bg-ink/90"
            )}
          >
            Build
          </a>
        </div>
      </div>
    </header>
  );
}
