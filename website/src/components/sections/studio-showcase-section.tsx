"use client";

import { useState } from "react";
import Image from "next/image";
import { Check, Maximize2 } from "lucide-react";
import { PaperShaderStage } from "@/components/shaders/paper-shader-stage";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
  DialogTrigger,
} from "@/components/ui/dialog";
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs";
import {
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from "@/components/ui/tooltip";
import {
  HERO_SHADERS,
  PRODUCT_VIEWS,
  type HeroShaderOption,
  type ProductView,
} from "@/data/velo";
import { cn } from "@/lib/utils";

const STAGE_SHADERS = HERO_SHADERS.slice(0, 4);

export function StudioShowcaseSection() {
  const [viewId, setViewId] = useState<ProductView["id"]>("studio");
  const [shaderId, setShaderId] =
    useState<HeroShaderOption["id"]>("mesh-ocean");

  const activeView =
    PRODUCT_VIEWS.find((v) => v.id === viewId) ?? PRODUCT_VIEWS[0]!;

  return (
    <section
      id="studio"
      className="scroll-mt-16 border-b border-hairline py-24 sm:py-28"
    >
      <div className="mx-auto max-w-6xl space-y-10 px-5 sm:px-8">
        {/* Clean header + view/backdrop controls */}
        <div className="flex flex-col justify-between gap-6 lg:flex-row lg:items-end">
          <div className="max-w-xl space-y-2.5">
            <h2 className="text-3xl font-semibold tracking-[-0.035em] text-ink sm:text-4xl">
              Capture, edit, and ship in one native window.
            </h2>
            <p className="text-sm leading-relaxed text-ink-muted sm:text-[15px]">
              Switch views below to see Velo&apos;s non-destructive editor,
              live desktop drawing overlay, and built-in MCP &amp; S3 settings.
            </p>
          </div>

          <div className="flex flex-wrap items-center gap-3">
            <Tabs
              value={viewId}
              onValueChange={(v) => setViewId(v as ProductView["id"])}
            >
              <TabsList className="h-9 rounded-full border border-hairline bg-card p-1">
                {PRODUCT_VIEWS.map((view) => (
                  <TabsTrigger
                    key={view.id}
                    value={view.id}
                    className="rounded-full px-3.5 text-xs text-ink-muted data-active:bg-subtle data-active:text-ink cursor-pointer"
                  >
                    {view.label}
                  </TabsTrigger>
                ))}
              </TabsList>
            </Tabs>

            <div
              role="radiogroup"
              aria-label="Preview backdrop shader"
              className="flex items-center gap-2 rounded-full border border-hairline bg-card px-3 py-2"
            >
              {STAGE_SHADERS.map((option) => {
                const selected = option.id === shaderId;
                return (
                  <Tooltip key={option.id}>
                    <TooltipTrigger
                      render={
                        <button
                          type="button"
                          role="radio"
                          aria-checked={selected}
                          aria-label={`${option.label} backdrop`}
                          onClick={() => setShaderId(option.id)}
                          className={cn(
                            "h-3.5 w-3.5 rounded-full transition-transform cursor-pointer",
                            selected
                              ? "scale-115 ring-2 ring-ink ring-offset-2 ring-offset-card"
                              : "opacity-65 hover:opacity-100"
                          )}
                          style={{ backgroundColor: option.swatch }}
                        />
                      }
                    />
                    <TooltipContent side="top" className="font-mono text-[11px]">
                      {option.label}
                    </TooltipContent>
                  </Tooltip>
                );
              })}
            </div>
          </div>
        </div>

        {/* Paper-Shader framed macOS screenshot */}
        <div className="relative isolate overflow-hidden rounded-3xl border border-hairline-strong bg-card p-3 shadow-[0_40px_120px_-30px_rgba(0,0,0,0.95)] sm:p-6 lg:p-8">
          <div className="pointer-events-none absolute inset-0 z-0">
            <PaperShaderStage variant={shaderId} className="h-full w-full" />
            <div className="absolute inset-0 bg-[radial-gradient(ellipse_at_center,transparent_40%,rgba(5,5,7,0.52)_100%)]" />
          </div>

          <div className="relative z-10 overflow-hidden rounded-2xl border border-white/18 bg-[#0a0c12] shadow-[0_28px_80px_-20px_rgba(0,0,0,0.95)]">
            <div className="relative aspect-[16/10] w-full">
              <Image
                key={activeView.imageSrc}
                src={activeView.imageSrc}
                alt={activeView.imageAlt}
                width={activeView.width}
                height={activeView.height}
                priority={activeView.id === "studio"}
                sizes="(max-width: 768px) 100vw, (max-width: 1280px) 92vw, 1100px"
                className="h-full w-full object-contain bg-[#0a0c12]"
              />

              <Dialog>
                <DialogTrigger
                  render={
                    <button
                      type="button"
                      aria-label="Inspect full resolution screenshot"
                      className="absolute right-3 bottom-3 inline-flex h-8 w-8 items-center justify-center rounded-full border border-white/18 bg-black/70 text-ink/90 backdrop-blur-md transition-colors hover:bg-black/90 hover:text-ink cursor-pointer"
                    />
                  }
                >
                  <Maximize2 className="size-3.5" aria-hidden="true" />
                </DialogTrigger>
                <DialogContent className="max-w-[min(94vw,1220px)] sm:max-w-[min(94vw,1220px)] border-hairline-strong bg-[#09090d] p-4">
                  <DialogHeader>
                    <DialogTitle className="text-sm font-medium text-ink">
                      {activeView.title}
                    </DialogTitle>
                    <DialogDescription className="text-xs text-ink-muted">
                      {activeView.description}
                    </DialogDescription>
                  </DialogHeader>
                  <div className="overflow-hidden rounded-xl border border-hairline bg-[#0a0c12]">
                    <Image
                      src={activeView.imageSrc}
                      alt={activeView.imageAlt}
                      width={activeView.width}
                      height={activeView.height}
                      sizes="94vw"
                      className="h-auto w-full object-contain"
                    />
                  </div>
                </DialogContent>
              </Dialog>
            </div>
          </div>
        </div>

        {/* Clear view explanation right below the screenshot */}
        <div className="grid gap-6 rounded-2xl border border-hairline bg-card/80 p-6 lg:grid-cols-12 lg:items-center">
          <div className="space-y-2 lg:col-span-6">
            <h3 className="text-lg font-semibold tracking-tight text-ink">
              {activeView.title}
            </h3>
            <p className="text-sm leading-relaxed text-ink-muted">
              {activeView.description}
            </p>
          </div>

          <ul className="space-y-2.5 lg:col-span-6 lg:border-l lg:border-hairline lg:pl-6">
            {activeView.points.map((point) => (
              <li
                key={point}
                className="flex items-start gap-2.5 text-xs leading-relaxed text-ink-secondary sm:text-[13px]"
              >
                <Check
                  className="mt-0.5 size-3.5 shrink-0 text-ink"
                  aria-hidden="true"
                />
                <span>{point}</span>
              </li>
            ))}
          </ul>
        </div>
      </div>
    </section>
  );
}
