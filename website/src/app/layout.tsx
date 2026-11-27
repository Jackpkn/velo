import type { Metadata, Viewport } from "next";
import { Geist, Geist_Mono, Instrument_Serif } from "next/font/google";
import { TooltipProvider } from "@/components/ui/tooltip";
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

export const metadata: Metadata = {
  metadataBase: new URL(
    process.env.NEXT_PUBLIC_SITE_URL ?? "https://github.com/Jackpkn/velo"
  ),
  title: "Velo — Native macOS Screen Recorder & Studio",
  description:
    "Instant capture, auto-zoom studio, live drawing, velo-mcp handoff for AI coding agents, and S3 sharing in a 1.6 MB pure-Swift macOS app.",
  openGraph: {
    title: "Velo — Native macOS Screen Recorder & Studio",
    description:
      "Instant capture, auto-zoom studio, live drawing, MCP handoff, and S3 sharing in a 1.6 MB pure-Swift macOS app.",
    type: "website",
    images: [
      {
        url: "/images/editor-studio.png",
        width: 2560,
        height: 1600,
        alt: "Velo macOS Library and Studio Editor",
      },
    ],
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
