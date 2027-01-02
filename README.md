# AtomicGraphics

Capa de geometría y gráficos 2D del **Atomic SDK**, compatible con `CoreGraphics`. Su motor 2D en GPU es **Skia**.

## De qué se encarga
- **Geometría:** `CGPoint`, `CGSize`, `CGRect` y `CGAffineTransform`.
- **Dibujo y rutas:** `CGContext`, `CGPath`, `CGColor` y `CGImage`, con la semántica de CoreGraphics. Incluye la matriz de transformación, la matriz de texto, los glifos, el antialias y el suavizado de fuentes, y dibujar imágenes con interpolación.
- **Motor 2D, Skia (`CSkia`):** el puente en C++ con Skia (`chrome/m160`, Ganesh) que dibuja en la GPU.
  - **macOS:** Metal. `AtomicRender` lo usa para dibujar las ventanas de AtomicUI.
  - **Windows:** Direct3D 12 (WARP cuando no hay una GPU utilizable). Por ahora dibuja fuera de pantalla; falta conectarlo a las ventanas.
- **Respaldo en CPU:** en macOS, el `CoreGraphics` del sistema (re-exportado); en Windows, **Direct2D** y un rasterizador por software.

## Skia es opcional
Sin Skia compilado, `CSkia` queda vacío (`skb_available() == 0`) y todo se dibuja con CoreGraphics o Direct2D, como siempre. Con Skia compilado, las ventanas lo usan cuando `ATOMIC_SKIA=1`. Por ahora no está encendido por defecto.

Skia no viene en este repo: se compila al lado de los repos, en `../Skia`, o donde diga `ATOMIC_SKIA_PATH`.

```sh
# macOS: clona Skia (unos 320 MB) la primera vez y lo compila con Metal y CoreText. Necesita git, python3 y ninja.
Scripts/build-skia.sh
```

```powershell
# Windows: skia.lib con Direct3D 12, compilado con el clang-cl de Swift y /MD.
Scripts\build-skia-win.ps1
```

## Dependencias
- No depende de otros módulos Atomic.
- Usa los frameworks gráficos del sistema: CoreGraphics y Metal en macOS; Direct2D, Direct3D 12 y WIC en Windows.
- Skia es opcional, según lo descrito arriba.
