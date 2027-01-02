#ifndef D2D_RENDER_TARGET_H
#define D2D_RENDER_TARGET_H

#include "D2DTypes.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Creates an ID2D1HwndRenderTarget associated with a Win32 HWND.
D2DRenderTargetRef D2DRenderTargetCreateHwnd(D2DFactoryRef factory, void* hwnd, D2DSize size);

/// Releases a Direct2D Render Target reference.
void D2DRenderTargetRelease(D2DRenderTargetRef target);

/// Begins drawing on the render target.
void D2DRenderTargetBeginDraw(D2DRenderTargetRef target);

/// Ends drawing on the render target. Returns 0 (S_OK) on success or HRESULT code.
int32_t D2DRenderTargetEndDraw(D2DRenderTargetRef target);

/// Resizes the HWND render target buffer when the window size changes.
int32_t D2DRenderTargetResize(D2DRenderTargetRef target, D2DSize size);

/// Clears the render target with the specified color.
void D2DRenderTargetClear(D2DRenderTargetRef target, D2DColor color);

/// Fills a rectangle with the specified color and opacity.
void D2DRenderTargetFillRectangle(D2DRenderTargetRef target, D2DRect rect, D2DColor color);

/// Draws a rectangle outline with the specified color, line width, and opacity.
void D2DRenderTargetDrawRectangle(D2DRenderTargetRef target, D2DRect rect, D2DColor color, double strokeWidth);

/// Fills a rounded rectangle with the specified corner radii, color, and opacity.
void D2DRenderTargetFillRoundedRectangle(D2DRenderTargetRef target, D2DRoundedRect roundedRect, D2DColor color);

/// Draws a rounded rectangle outline with the specified corner radii, color, stroke width, and opacity.
void D2DRenderTargetDrawRoundedRectangle(D2DRenderTargetRef target, D2DRoundedRect roundedRect, D2DColor color, double strokeWidth);

/// Fills an ellipse with the specified color.
void D2DRenderTargetFillEllipse(D2DRenderTargetRef target, D2DEllipse ellipse, D2DColor color);

/// Draws an ellipse outline with the specified color and stroke width.
void D2DRenderTargetDrawEllipse(D2DRenderTargetRef target, D2DEllipse ellipse, D2DColor color, double strokeWidth);

/// Fills a Direct2D path geometry.
void D2DRenderTargetFillGeometry(D2DRenderTargetRef target, D2DGeometryRef geometry, D2DColor color);

/// Draws a Direct2D path geometry outline.
void D2DRenderTargetDrawGeometry(D2DRenderTargetRef target, D2DGeometryRef geometry, D2DColor color, double strokeWidth);

/// Draws text using DirectWrite and Direct2D.
void D2DRenderTargetDrawText(
    D2DRenderTargetRef target,
    const wchar_t* text,
    uint32_t textLength,
    const wchar_t* fontName,
    float fontSize,
    D2DRect layoutRect,
    D2DColor color
);

/// Pushes an axis-aligned clipping rectangle onto the render target.
void D2DRenderTargetPushAxisAlignedClip(D2DRenderTargetRef target, D2DRect clipRect);

/// Pops the top-most clipping rectangle off the render target.
void D2DRenderTargetPopAxisAlignedClip(D2DRenderTargetRef target);

/// Saves the drawing state, and moves what is drawn from now on by (dx, dy). Returns the saved state, to give back to
/// `D2DRenderTargetPopTranslation`, or null if it could not be saved.
void* D2DRenderTargetPushTranslation(D2DRenderTargetRef target, double dx, double dy);

/// Restores the drawing state that `D2DRenderTargetPushTranslation` saved.
void D2DRenderTargetPopTranslation(D2DRenderTargetRef target, void* savedState);

/// Draws what comes next as one group with `opacity`, over what is already drawn, until it is popped. Returns the
/// layer, to give back to `D2DRenderTargetPopOpacity`, or null if it could not be made.
void* D2DRenderTargetPushOpacity(D2DRenderTargetRef target, double opacity);

/// Ends the group that `D2DRenderTargetPushOpacity` began.
void D2DRenderTargetPopOpacity(D2DRenderTargetRef target, void* layer);

/// Fills a rectangle with a linear gradient from startPoint to endPoint between startColor and endColor.
void D2DRenderTargetFillLinearGradient(
    D2DRenderTargetRef target,
    D2DRect rect,
    D2DPoint startPoint,
    D2DPoint endPoint,
    D2DColor startColor,
    D2DColor endColor
);

/// Retains an `IDWriteFontFace*` (Windows only; no-op elsewhere).
void D2DFontFaceRetain(void* fontFace);

/// Releases an `IDWriteFontFace*` (Windows only; no-op elsewhere).
void D2DFontFaceRelease(void* fontFace);

/// Looks up a regular system font by family name and returns a retained `IDWriteFontFace*`, or NULL if not found.
void* D2DFontFaceCreateByName(const wchar_t* familyName);

/// Returns the glyph index for a Unicode code point in an `IDWriteFontFace*` (0 if missing or unavailable).
uint16_t D2DFontFaceGetGlyphIndex(void* fontFace, uint32_t codePoint);

/// Sets the antialias mode for geometry and shapes (true = per-primitive, false = aliased).
void D2DRenderTargetSetAntialiasMode(D2DRenderTargetRef target, bool antialiased);

/// Sets the text antialias mode: 0 = aliased, 1 = grayscale, 2 = default (ClearType when supported).
void D2DRenderTargetSetTextAntialiasMode(D2DRenderTargetRef target, int32_t mode);

/// Draws positioned glyphs of an `IDWriteFontFace*` with a 6-element CoreGraphics affine transform `[a, b, c, d, tx, ty]`
/// mapping Y-up CoreText glyph space to the render target's coordinate space.
void D2DRenderTargetDrawGlyphRun(
    D2DRenderTargetRef target,
    void* fontFace,
    float fontSize,
    const uint16_t* glyphs,
    const D2DPoint* positions,
    uint32_t count,
    const double* matrix6,
    D2DColor color
);

/// As `D2DRenderTargetDrawGlyphRun`, selecting the DirectWrite measuring mode:
/// 0 = DWRITE_MEASURING_MODE_NATURAL, 1 = DWRITE_MEASURING_MODE_GDI_CLASSIC, 2 = DWRITE_MEASURING_MODE_GDI_NATURAL.
void D2DRenderTargetDrawGlyphRunWithMode(
    D2DRenderTargetRef target,
    void* fontFace,
    float fontSize,
    const uint16_t* glyphs,
    const D2DPoint* positions,
    uint32_t count,
    const double* matrix6,
    D2DColor color,
    int32_t measuringMode
);

/// Draws a straight 8-bit RGBA bitmap into `destRect` transformed by a 6-element affine matrix `[a, b, c, d, tx, ty]`,
/// with `opacity` and either nearest-neighbor (`nearestNeighbor == true`) or linear interpolation.
void D2DRenderTargetDrawBitmap(
    D2DRenderTargetRef target,
    const uint8_t* rgbaStraight,
    uint32_t pixelWidth,
    uint32_t pixelHeight,
    D2DRect destRect,
    const double* matrix6,
    double opacity,
    bool nearestNeighbor
);

/// Creates a software/WIC offscreen Direct2D render target (premultiplied BGRA8) for pixel readback and tests.
D2DRenderTargetRef D2DRenderTargetCreateWicOffscreen(int32_t width, int32_t height);

/// Copies the premultiplied BGRA8 pixels of a WIC offscreen render target created by `D2DRenderTargetCreateWicOffscreen`.
bool D2DRenderTargetReadWicPixels(D2DRenderTargetRef target, uint8_t* outBGRA, uint32_t rowBytes);

#ifdef __cplusplus
}
#endif

#endif /* D2D_RENDER_TARGET_H */
