import type { Metadata, Viewport } from "next";
import { Geist, Geist_Mono, Instrument_Serif } from "next/font/google";
import { TooltipProvider } from "@/components/ui/tooltip";
import { getSiteUrl } from "@/lib/site-url";
import "./globals.css";

const geistSans = Geist({
  subsets: ["latin"],
  variable: "--font-geist-sans",
  display: "swap",
});

const geistMono = Geist_Mono({
  subsets: ["latin"],
  variable: "--font-geist-mono",
  display: "swap",
});

const instrumentSerif = Instrument_Serif({
  subsets: ["latin"],
  weight: ["400"],
  style: ["normal", "italic"],
  variable: "--font-instrument-serif",
  display: "swap",
});

const siteUrl = getSiteUrl();

export const metadata: Metadata = {
  metadataBase: new URL(siteUrl),
  applicationName: "Velo",
  title: {
    default: "Velo | Native macOS Screen Recorder & Studio",
    template: "%s | Velo",
  },
  description:
    "Instant capture, auto-zoom studio, live drawing, velo-mcp handoff for AI coding agents, and S3 sharing in a native pure-Swift macOS app.",
  keywords: [
    "Velo",
    "macOS screen recorder",
    "Swift 6",
    "ScreenCaptureKit",
    "velo-mcp",
    "MCP server",
    "AI coding agents",
    "Cloudflare R2",
    "S3 screen sharing",
  ],
  alternates: {
    canonical: "/",
  },
  openGraph: {
    type: "website",
    url: "/",
    siteName: "Velo",
    title: "Velo | Native macOS Screen Recorder & Studio",
    description:
      "Instant capture, auto-zoom studio, live drawing, MCP handoff, and S3 sharing in a native pure-Swift macOS app.",
  },
  twitter: {
    card: "summary_large_image",
    title: "Velo | Native macOS Screen Recorder & Studio",
    description:
      "Instant capture, auto-zoom studio, live drawing, MCP handoff, and S3 sharing in a native pure-Swift macOS app.",
  },
};

export const viewport: Viewport = {
  themeColor: "#050507",
  colorScheme: "dark",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html
      lang="en"
      className={`dark ${geistSans.variable} ${geistMono.variable} ${instrumentSerif.variable}`}
      suppressHydrationWarning
    >
      <body className="min-h-dvh bg-canvas text-ink antialiased selection:bg-white/15 selection:text-ink">
        <TooltipProvider delay={150}>{children}</TooltipProvider>
      </body>
    </html>
  );
}
