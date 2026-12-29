# AtomicGraphics

Capa de geometría y gráficos 2D compatible con `CoreGraphics` del **Atomic SDK**.

Su función es ofrecer las primitivas y operaciones de dibujo necesarias para el resto del stack, usando **Direct2D** en Windows y el framework nativo del sistema en macOS.

## De qué se encarga
- **Geometría:** `CGPoint`, `CGSize`, `CGRect` y `CGAffineTransform`.
- **Dibujo:** `CGContext` sobre `ID2D1RenderTarget` / `ID2D1DeviceContext` en Windows.
- **Rutas y formas:** `CGPath` y `CGMutablePath` sobre `ID2D1PathGeometry`.
- **Color:** `CGColor` (valores RGBA en punto flotante).
- **Plataformas:** **Direct2D** en Windows; puente/re-exportación a `CoreGraphics` del sistema en macOS.
