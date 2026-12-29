# AtomicGraphics

Capa de geometría y gráficos 2D compatible con `CoreGraphics` del **Atomic SDK**.

## De qué se encarga
- **Geometría:** `CGPoint`, `CGSize`, `CGRect` y `CGAffineTransform`.
- **Dibujo y rutas:** `CGContext`, `CGPath` y `CGColor`.
- **Plataformas:** **Direct2D** en Windows y puente/re-exportación al `CoreGraphics` nativo del sistema en macOS.

## Dependencias
- Ninguna dependencia de otros módulos Atomic (usa únicamente frameworks gráficos del sistema operativo).
