import { ImageResponse } from "next/og";

export const alt = "Velo | Native macOS Screen Recorder & Studio";
export const size = { width: 1200, height: 630 };
export const contentType = "image/png";

const PILLARS = [
  "ScreenCaptureKit",
  "Auto-Zoom Studio",
  "Live Drawing",
  "velo-mcp",
  "BYO S3",
];

export default function OpenGraphImage() {
  return new ImageResponse(
    (
      <div
        style={{
          width: "100%",
          height: "100%",
          display: "flex",
          flexDirection: "column",
          justifyContent: "space-between",
          padding: "64px 72px",
          backgroundColor: "#050507",
          backgroundImage:
            "radial-gradient(circle at 82% 18%, rgba(56, 189, 248, 0.28), transparent 46%), radial-gradient(circle at 18% 88%, rgba(242, 124, 99, 0.24), transparent 44%)",
          color: "#f5f5f7",
          fontFamily: "system-ui, -apple-system, BlinkMacSystemFont, sans-serif",
        }}
      >
        {/* Top brand mark */}
        <div
          style={{
            display: "flex",
            alignItems: "center",
            justifyContent: "space-between",
          }}
        >
          <div style={{ display: "flex", alignItems: "center", gap: 18 }}>
            <div
              style={{
                width: 52,
                height: 52,
                borderRadius: 14,
                background: "linear-gradient(145deg, #171923, #07070b)",
                border: "1.5px solid rgba(255,255,255,0.18)",
                display: "flex",
                alignItems: "center",
                justifyContent: "center",
              }}
            >
              <div
                style={{
                  width: 24,
                  height: 24,
                  borderRadius: "9999px",
                  border: "5.5px solid #ff453a",
                  backgroundColor: "#090a0f",
                }}
              />
            </div>
            <span
              style={{
                fontSize: 30,
                fontWeight: 700,
                letterSpacing: "-0.03em",
              }}
            >
              Velo
            </span>
          </div>

          <div
            style={{
              display: "flex",
              alignItems: "center",
              gap: 10,
              padding: "10px 18px",
              borderRadius: 9999,
              border: "1px solid rgba(255,255,255,0.14)",
              backgroundColor: "rgba(255,255,255,0.04)",
              fontSize: 18,
              color: "#c7c7cc",
            }}
          >
            macOS 15+ · Native Swift 6
          </div>
        </div>

        {/* Center headline */}
        <div
          style={{
            display: "flex",
            flexDirection: "column",
            gap: 20,
            maxWidth: 960,
          }}
        >
          <div
            style={{
              fontSize: 74,
              fontWeight: 700,
              lineHeight: 1.04,
              letterSpacing: "-0.045em",
            }}
          >
            Screen recording, rebuilt for macOS.
          </div>
          <div
            style={{
              fontSize: 28,
              lineHeight: 1.4,
              color: "#9e9ea6",
              maxWidth: 840,
            }}
          >
            Instant capture, non-destructive studio, live desktop drawing, AI
            agent MCP handoff, and bring-your-own S3 sharing.
          </div>
        </div>

        {/* Bottom capability strip */}
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: 14,
            flexWrap: "wrap",
          }}
        >
          {PILLARS.map((item) => (
            <div
              key={item}
              style={{
                padding: "9px 18px",
                borderRadius: 9999,
                border: "1px solid rgba(255,255,255,0.14)",
                backgroundColor: "rgba(11,11,16,0.8)",
                fontSize: 18,
                color: "#d4d4d8",
              }}
            >
              {item}
            </div>
          ))}
        </div>
      </div>
    ),
    { ...size }
  );
}
