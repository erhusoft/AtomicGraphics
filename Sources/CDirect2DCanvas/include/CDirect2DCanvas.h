// A canvas over Direct2D with what CoreGraphics has: state, clips, groups, gradients, images and effects.
// It is only built for Windows.
#ifndef CDIRECT2D_CANVAS_H
#define CDIRECT2D_CANVAS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct D2DCanvas D2DCanvas;
typedef struct D2DCanvasImage D2DCanvasImage;

typedef enum { D2DCanvasMove = 0, D2DCanvasLine, D2DCanvasQuad, D2DCanvasCubic, D2DCanvasClose } D2DCanvasVerb;

/// A path: a verb for each element, and the coordinates of their points one after another.
typedef struct {
    const uint8_t *verbs;
    size_t count;
    const double *points;
    bool isEvenOdd;
} D2DCanvasPath;

typedef enum { D2DCanvasSolid = 0, D2DCanvasLinear, D2DCanvasRadial, D2DCanvasConic } D2DCanvasPaintKind;

/// Colors are red, green, blue and alpha in sRGB, not premultiplied. Each stop is its place and its color.
typedef struct {
    int32_t kind;
    double color[4];
    const double *stops;
    size_t stopCount;
    /// Linear: x and y of the start and of the end. Radial: center, first and last radius, height scale. Conic: center, angle.
    double values[5];
} D2DCanvasPaint;

typedef struct {
    double width;
    int32_t cap;   // butt, round, square
    int32_t join;  // miter, round, bevel
    double miterLimit;
    const double *dash;
    size_t dashCount;
    double dashPhase;
} D2DCanvasStroke;

/// Paints some characters of a text otherwise.
typedef struct {
    uint32_t location;
    uint32_t length;
    D2DCanvasPaint paint;
} D2DCanvasTextPart;

typedef struct {
    double blur;
    double offsetX, offsetY;
    double color[4];
    int32_t blend;
    bool isAbove, isAlone, isInverted;
} D2DCanvasShadow;

D2DCanvas *D2DCanvasCreate(void);
void D2DCanvasDestroy(D2DCanvas *canvas);

/// Starts drawing for `target`, an ID2D1RenderTarget. What was drawn before is kept, unless `keeps` ends up false.
bool D2DCanvasBegin(D2DCanvas *canvas, void *target, uint32_t width, uint32_t height, double scale, bool *keeps);
/// Ends drawing, and puts all of it in the target, in points of the target. False when the device was lost.
bool D2DCanvasEnd(D2DCanvas *canvas, double x, double y);
/// Starts a bitmap of its own, to be read with `D2DCanvasEndBitmap`.
bool D2DCanvasBeginBitmap(D2DCanvas *canvas, uint32_t width, uint32_t height, double scale);
/// Gives the pixels: blue, green, red and alpha, premultiplied, `width * 4` bytes in a row.
bool D2DCanvasEndBitmap(D2DCanvas *canvas, uint8_t *pixels);

/// Erases a rectangle and draws only there until `D2DCanvasEndArea`.
void D2DCanvasBeginArea(D2DCanvas *canvas, double x, double y, double width, double height);
void D2DCanvasEndArea(D2DCanvas *canvas);

void D2DCanvasSave(D2DCanvas *canvas);
void D2DCanvasRestore(D2DCanvas *canvas);
void D2DCanvasConcatenate(D2DCanvas *canvas, double a, double b, double c, double d, double tx, double ty);
void D2DCanvasSetOpacity(D2DCanvas *canvas, double opacity);
void D2DCanvasSetBlend(D2DCanvas *canvas, int32_t mode);
/// The matrix from points to pixels: a, b, c, d, tx, ty.
void D2DCanvasGetMatrix(D2DCanvas *canvas, double *values);

void D2DCanvasFill(D2DCanvas *canvas, const D2DCanvasPath *path, const D2DCanvasPaint *paint);
void D2DCanvasFillRect(D2DCanvas *canvas, double x, double y, double width, double height, const D2DCanvasPaint *paint);
void D2DCanvasFillRounded(D2DCanvas *canvas, double x, double y, double width, double height, double radius, const D2DCanvasPaint *paint);
void D2DCanvasFillEllipse(D2DCanvas *canvas, double cx, double cy, double rx, double ry, const D2DCanvasPaint *paint);
void D2DCanvasStrokePath(D2DCanvas *canvas, const D2DCanvasPath *path, const D2DCanvasPaint *paint, const D2DCanvasStroke *stroke);
void D2DCanvasStrokeEllipse(D2DCanvas *canvas, double cx, double cy, double rx, double ry, const D2DCanvasPaint *paint, const D2DCanvasStroke *stroke);
void D2DCanvasDrawLine(D2DCanvas *canvas, double x0, double y0, double x1, double y1, const D2DCanvasPaint *paint, const D2DCanvasStroke *stroke);
/// Draws premultiplied RGBA8 pixels (`width * 4` stride) at device pixel coordinates `(x, y)`.
void D2DCanvasDrawRGBA(D2DCanvas *canvas, const uint8_t *pixels, uint32_t width, uint32_t height, double x, double y);
void D2DCanvasClip(D2DCanvas *canvas, const D2DCanvasPath *path, bool isAliased);
void D2DCanvasClipRect(D2DCanvas *canvas, double x, double y, double width, double height);

/// Draws an IDWriteTextLayout with its top left corner at a point.
void D2DCanvasDrawText(D2DCanvas *canvas, void *layout, double x, double y, const D2DCanvasPaint *paint,
                       const D2DCanvasTextPart *parts, size_t partCount);

/// Draws the part `source` (x, y, width, height in pixels, or null for all) of an image. With a tint it is a stencil.
void D2DCanvasDrawImage(D2DCanvas *canvas, D2DCanvasImage *image, const double *source, const double *place,
                        int32_t interpolation, const double *tint, bool isAntialiased);

/// Groups. Each `Begin` needs its `End`, and nests with save and restore.
void D2DCanvasBeginLayer(D2DCanvas *canvas, double opacity);
void D2DCanvasEndLayer(D2DCanvas *canvas);
void D2DCanvasBeginApart(D2DCanvas *canvas);
void D2DCanvasEndBlend(D2DCanvas *canvas, int32_t mode, double opacity);
void D2DCanvasEndShadow(D2DCanvas *canvas, const D2DCanvasShadow *shadow, double opacity);
void D2DCanvasEndBlur(D2DCanvas *canvas, double radius);
/// Four rows of five numbers.
void D2DCanvasEndColorMatrix(D2DCanvas *canvas, const double *rows);
void D2DCanvasEndThreshold(D2DCanvas *canvas, double low, double high, const double *color);
/// The nine numbers of a projection of points from a corner: a, b, c, d, tx, ty, x and y perspective, depth.
void D2DCanvasEndProjection(D2DCanvas *canvas, const double *values, double x, double y);

/// What is drawn between both, from the corner of `bounds`, is a mask for what follows up to the restore.
void D2DCanvasBeginMask(D2DCanvas *canvas);
void D2DCanvasClipToMask(D2DCanvas *canvas, double x, double y, double width, double height);

/// Images, from the bytes of a file or from pixels: red, green, blue and alpha, not premultiplied.
D2DCanvasImage *D2DCanvasImageDecode(const uint8_t *bytes, size_t count);
D2DCanvasImage *D2DCanvasImageCreate(const uint8_t *pixels, uint32_t width, uint32_t height);
void D2DCanvasImageRelease(D2DCanvasImage *image);
void D2DCanvasImageGetSize(D2DCanvasImage *image, uint32_t *width, uint32_t *height);
/// Premultiplied BGRA8 pixels of `image` (width * height * 4 bytes), valid while `image` is retained.
const uint8_t *D2DCanvasImageGetPixels(D2DCanvasImage *image);

#ifdef __cplusplus
}
#endif
#endif
