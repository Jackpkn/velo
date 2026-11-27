import { HeroSection } from "@/components/sections/hero-section";
import { InstallSection } from "@/components/sections/install-section";
import { McpSection } from "@/components/sections/mcp-section";
import { SiteFooter } from "@/components/sections/site-footer";
import { SiteHeader } from "@/components/sections/site-header";
import { StudioShowcaseSection } from "@/components/sections/studio-showcase-section";
import { VisualShowcaseSection } from "@/components/sections/visual-showcase-section";

export default function HomePage() {
  return (
    <div className="min-h-dvh bg-canvas text-ink">
      <SiteHeader />
      <main>
        <HeroSection />
        <StudioShowcaseSection />
        <VisualShowcaseSection />
        <McpSection />
        <InstallSection />
      </main>
      <SiteFooter />
    </div>
  );
}
