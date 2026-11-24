# CoreGraphics (Direct2D Backend)

This package provides the Apple-compatible `CoreGraphics` API on Windows backed by **Direct2D (D2D)**.
On Darwin/macOS, it can re-export or bridge to system CoreGraphics.

## Core Capabilities
- Geometry: `CGPoint`, `CGSize`, `CGRect`, `CGAffineTransform`
- Drawing: `CGContext` backed by `ID2D1RenderTarget` / `ID2D1DeviceContext`
- Paths: `CGPath`, `CGMutablePath` backed by `ID2D1PathGeometry`
- Colors: `CGColor` (RGBA float values)
