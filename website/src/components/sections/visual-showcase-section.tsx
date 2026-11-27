import { BorderBeamCard } from "@/components/raster/border-beam-card";
import { DataBeamHub } from "@/components/raster/data-beam-hub";
import { EncryptionCipherVault } from "@/components/raster/encryption-cipher-vault";
import { KbdShortcutDock } from "@/components/raster/kbd-shortcut-dock";
import { PhosphorWaveform } from "@/components/raster/phosphor-waveform";
import { SpotlightBentoCard } from "@/components/raster/spotlight-bento-card";
import { SHORTCUT_KEYS, STORAGE_PROVIDERS } from "@/data/velo";

export function VisualShowcaseSection() {
  return (
    <section
      id="features"
      className="scroll-mt-16 border-b border-hairline py-24 sm:py-28"
    >
      <div className="mx-auto max-w-6xl space-y-12 px-5 sm:px-8">
        <div className="max-w-2xl space-y-2.5">
          <h2 className="text-3xl font-semibold tracking-[-0.035em] text-ink sm:text-4xl">
            Engineered on pure Apple frameworks.
          </h2>
          <p className="text-sm leading-relaxed text-ink-muted sm:text-[15px]">
            Zero Electron, zero FFmpeg bundles, zero third-party SDKs. Every
            stage from ScreenCaptureKit capture to Keychain-signed S3 uploads
            runs natively in Swift.
          </p>
        </div>

        {/* Strictly symmetrical 2x2 grid: uniform 50/50 columns and identical 220px visual containers */}
        <div className="grid grid-cols-1 gap-5 md:grid-cols-2">
          {/* Card 1: Zero-Copy Flow */}
          <BorderBeamCard
            accentColor="#38bdf8"
            secondaryColor="#f5f5f7"
            durationSec={9}
            className="h-full"
            innerClassName="flex h-full flex-col justify-between gap-5 p-6"
          >
            <div className="space-y-1.5">
              <h3 className="text-lg font-semibold tracking-tight text-ink">
                Zero-copy capture &amp; render flow
              </h3>
              <p className="text-sm leading-relaxed text-ink-muted">
                ScreenCaptureKit IOSurfaces stream directly into VideoToolbox
                hardware encoding. One shared compositor drives both 60 fps
                editor preview and final MP4 or GIF export.
              </p>
            </div>

            <DataBeamHub
              hubLabel="VELOCORE"
              sources={["SCStream", "Camera", "Clicks"]}
              targets={["MP4 / GIF", "MCP / S3"]}
              accentColor="#38bdf8"
              className="h-[220px] w-full shrink-0 rounded-xl border border-hairline bg-[#060609]"
            />

            <div className="flex flex-wrap items-center justify-between gap-2 border-t border-hairline pt-3 font-mono text-[11px] text-ink-muted">
              <span>H.264 / HEVC hardware encode</span>
              <span className="text-ink-secondary">Non-destructive sidecars</span>
            </div>
          </BorderBeamCard>

          {/* Card 2: Security & Bring-Your-Own S3 */}
          <SpotlightBentoCard
            glowRgb="52, 211, 153"
            className="flex h-full flex-col justify-between gap-5"
          >
            <div className="space-y-1.5">
              <h3 className="text-lg font-semibold tracking-tight text-ink">
                On-device privacy &amp; BYO storage
              </h3>
              <p className="text-sm leading-relaxed text-ink-muted">
                Local Vision OCR detects and blurs API keys, JWTs, .env secrets,
                and emails before export. Uploads sign natively with AWS SigV4
                using secrets stored in macOS Keychain.
              </p>
            </div>

            <EncryptionCipherVault
              accentColor="#34d399"
              backgroundColor="#060609"
              className="h-[220px] w-full shrink-0 rounded-xl border border-hairline"
            />

            <div className="flex flex-wrap items-center justify-between gap-2 border-t border-hairline pt-3 font-mono text-[11px] text-ink-muted">
              <span>{STORAGE_PROVIDERS.join(" · ")}</span>
              <span className="text-ink-secondary">Keychain SigV4</span>
            </div>
          </SpotlightBentoCard>

          {/* Card 3: Audio DSP */}
          <SpotlightBentoCard
            glowRgb="232, 121, 94"
            className="flex h-full flex-col justify-between gap-5"
          >
            <div className="space-y-1.5">
              <h3 className="text-lg font-semibold tracking-tight text-ink">
                Studio audio DSP &amp; clean mixdown
              </h3>
              <p className="text-sm leading-relaxed text-ink-muted">
                Records microphone and Mac system audio on separate tracks, then
                applies Accelerate high-pass voice isolation, loudness
                normalization, and automatic system ducking around speech.
              </p>
            </div>

            <PhosphorWaveform
              accentColor="#f27c63"
              secondaryColor="#38bdf8"
              backgroundColor="#060609"
              className="h-[220px] w-full shrink-0 rounded-xl border border-hairline"
            />

            <div className="flex flex-wrap items-center justify-between gap-2 border-t border-hairline pt-3 font-mono text-[11px] text-ink-muted">
              <span>Voice isolation · Auto-duck</span>
              <span className="text-ink-secondary">Direct .m4a &amp; AAC</span>
            </div>
          </SpotlightBentoCard>

          {/* Card 4: Live Drawing, Shortcuts & Deep Links */}
          <SpotlightBentoCard
            glowRgb="56, 189, 248"
            className="flex h-full flex-col justify-between gap-5"
          >
            <div className="space-y-1.5">
              <h3 className="text-lg font-semibold tracking-tight text-ink">
                Live drawing, hotkeys &amp; automation
              </h3>
              <p className="text-sm leading-relaxed text-ink-muted">
                Annotate live with Pen, Arrow, Box, Highlighter, or 3.5s Laser
                Fade, control capture from any Space, or automate via{" "}
                <code className="font-mono text-ink-secondary">
                  velo://record
                </code>{" "}
                deep links. Click a key below to inspect.
              </p>
            </div>

            <div className="flex h-[220px] w-full shrink-0 items-center justify-center rounded-xl border border-hairline bg-[#060609] p-5">
              <KbdShortcutDock keys={SHORTCUT_KEYS} accentColor="#f27c63" />
            </div>

            <div className="flex flex-wrap items-center justify-between gap-2 border-t border-hairline pt-3 font-mono text-[11px] text-ink-muted">
              <span>velo://record · stop · pause · library</span>
              <span className="text-ink-secondary">Controls never recorded</span>
            </div>
          </SpotlightBentoCard>
        </div>
      </div>
    </section>
  );
}
