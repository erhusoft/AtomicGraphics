#pragma once
#include <stddef.h>
#include <stdint.h>

// Drawing with Skia on the GPU of the Mac, through Metal. Without Skia built (Scripts/build-skia.sh) the functions do
// nothing and `skb_available` answers 0.

#ifdef __cplusplus
extern "C" {
#endif

typedef struct skb_ctx skb_ctx;

/// 1 when Skia is built in.
int skb_available(void);

/// A context that draws off the screen, in a surface of `width` by `height` pixels with `msaa` samples.
skb_ctx *skb_create(int width, int height, int msaa);
/// A context on the device and queue of a CAMetalLayer, without a surface of its own.
skb_ctx *skb_create_with(void *device, void *queue);
void skb_destroy(skb_ctx *);

/// Starts a frame of the surface off the screen, cleared to the color.
void skb_begin(skb_ctx *, double scale, float r, float g, float b, float a);
/// Takes the next drawable of the layer and starts drawing in it, cleared to the color. Returns 0 when there is none.
int skb_begin_drawable(skb_ctx *, void *metalLayer, double scale, float r, float g, float b, float a);
/// Sends the frame off the screen to the GPU; with wait, returns once the GPU finished it.
void skb_finish(skb_ctx *, int wait);
/// Sends what was drawn and shows the drawable.
void skb_present(skb_ctx *);
/// Shows the drawable and copies its BGRA pixels, once the GPU finished them.
void skb_present_read(skb_ctx *, void *bgra, size_t rowBytes);
/// Copies the premultiplied RGBA pixels of the surface off the screen.
int skb_read(skb_ctx *, void *rgba, size_t rowBytes);

/// A surface that keeps what is drawn in it from one frame to the next, of `width` by `height` pixels; 0 when it cannot
/// be made. Each window has its own, in the context they share.
int skb_back_make(skb_ctx *, int width, int height, int space);
void skb_back_free(skb_ctx *, int back);
/// Starts drawing in a kept surface, over what it has, at `scale`. Returns 0 when there is no such surface.
int skb_back_begin(skb_ctx *, int back, double scale);
/// Copies a kept surface to the next drawable of the layer and shows it; with `bgra`, also copies the BGRA pixels once the
/// GPU finished them. Returns 0 when there is no drawable.
int skb_back_show(skb_ctx *, int back, void *metalLayer, void *bgra, size_t rowBytes);
/// Copies the pixel rectangle (x, y, w, h) inside the kept surface `back` to (x + dx, y + dy) on the GPU.
int skb_back_scroll(skb_ctx *, int back, int x, int y, int w, int h, int dx, int dy);
/// Copies the premultiplied RGBA pixels of the kept surface `back` in its color space. Returns 0 on failure.
int skb_back_read(skb_ctx *, int back, void *rgba, size_t rowBytes);
/// Makes clear what the clip lets through.
void skb_clear(skb_ctx *);

void skb_save(skb_ctx *);
void skb_restore(skb_ctx *);
/// How many states are saved, and going back to that many.
int skb_save_count(skb_ctx *);
void skb_restore_to(skb_ctx *, int count);
/// Draws what follows apart and puts it in at `alpha`, when it is restored; what is drawn goes only as far as the
/// rectangle x, y, w, h, in the coordinates there are, or as far as the clip when w is 0.
void skb_save_layer(skb_ctx *, float alpha, float x, float y, float w, float h);
/// As `skb_save_layer`, with a shadow of what is drawn, moved by dx, dy and blurred by `sigma`, in the coordinates there
/// are; the color is RGBA, not premultiplied.
void skb_save_layer_shadow(skb_ctx *, float alpha, float x, float y, float w, float h, float dx, float dy, float sigma,
                           float r, float g, float b, float a);
void skb_concat(skb_ctx *, double a, double b, double c, double d, double tx, double ty);

/// The path that the next fill, stroke or clip uses.
void skb_path_reset(skb_ctx *);
void skb_path_move(skb_ctx *, float x, float y);
void skb_path_line(skb_ctx *, float x, float y);
void skb_path_quad(skb_ctx *, float cx, float cy, float x, float y);
void skb_path_cubic(skb_ctx *, float c1x, float c1y, float c2x, float c2y, float x, float y);
void skb_path_close(skb_ctx *);
void skb_path_oval(skb_ctx *, float x, float y, float w, float h);

/// What the next fills and strokes paint instead of their color, until `skb_shader_clear`: a gradient of `count` colors
/// (RGBA, not premultiplied, mixed so) at `locations` in [0, 1], that goes on with its end colors beyond them.
void skb_shader_linear(skb_ctx *, float x0, float y0, float x1, float y1, const float *colors, const float *locations, int count);
/// Around `cx`, `cy` from `r0` to `r1`, in ellipses `heightScale` times as tall as they are wide.
void skb_shader_radial(skb_ctx *, float cx, float cy, float r0, float r1, float heightScale, const float *colors,
                       const float *locations, int count);
/// Turning clockwise on screen around `cx`, `cy` from `angle` radians.
void skb_shader_conic(skb_ctx *, float cx, float cy, float angle, const float *colors, const float *locations, int count);
void skb_shader_clear(skb_ctx *);
/// Whether the next fills and strokes paint only where there is paint already, as much as there is: a gradient over
/// letters.
void skb_paint_in(skb_ctx *, int isIn);
/// How what is drawn next mixes with what is behind it, as SkBlendMode numbers it: 3 is over, and 100 plus darker.
void skb_blend(skb_ctx *, int mode);
/// Opens a layer, up to skb_restore, mixed as a whole at alpha by mode.
void skb_save_layer_blend(skb_ctx *, float alpha, int mode);
/// Opens a surface of its own over the pixels the rectangle x, y, w, h of the coordinates there are takes, spread pixels
/// around, and when clips is not 0 only as far as the clip lets see and spread more: what follows is drawn there as it
/// would be here, up to skb_offscreen_end. Returns 0 when it cannot.
int skb_offscreen_begin(skb_ctx *, float x, float y, float w, float h, float spread, int clips);
/// Draws what was drawn in the surface opened last with each of its corners where a projection takes it: the point x, y
/// from the origin goes to (a x + c y + tx, b x + d y + ty) / (x xPerspective + y yPerspective + depth), with affine
/// being a, b, c, d, tx, ty. Nothing is drawn when a corner goes behind.
void skb_offscreen_end_projected(skb_ctx *, const double *affine, double xPerspective, double yPerspective, double depth,
                                 double originX, double originY, float alpha, int mode);
/// Draws what was drawn in the surface opened last where it was: blurred by sigma pixels when it is above 0, recolored by
/// a matrix of four rows of five numbers when there is one, at alpha, mixed by mode.
void skb_offscreen_end(skb_ctx *, float sigma, const float *matrix, float alpha, int mode);
/// As `skb_offscreen_end`, also keeping the filtered result as a texture when the surface was not clipped: returns its
/// image id (or 0) and writes its root device pixel rectangle into outX, outY, outW, outH.
int skb_offscreen_end_keep(skb_ctx *, float sigma, const float *matrix, float alpha, int mode,
                           float *outX, float *outY, float *outW, float *outH);
/// Draws what was drawn in the surface opened last with each pixel whose alpha is in [low, high] given (r, g, b, a)
/// (extended sRGB, smoothed over 2x2 pixel quads) and the rest clear, at alpha, mixed by mode.
void skb_offscreen_end_threshold(skb_ctx *, float low, float high, float r, float g, float b, float a, float alpha, int mode);
/// As `skb_offscreen_end_threshold`, keeping the filtered result as a texture when not clipped.
int skb_offscreen_end_threshold_keep(skb_ctx *, float low, float high, float r, float g, float b, float a, float alpha, int mode,
                                     float *outX, float *outY, float *outW, float *outH);
/// Draws what was drawn in the surface opened last with a shadow of (r, g, b, a) (extended sRGB), moved by (dx, dy) and
/// blurred by sigma device pixels, mixed by shadowBlend when above; options: 1 above, 2 only, 4 inverted.
void skb_offscreen_end_shadow(skb_ctx *, float dx, float dy, float sigma, float r, float g, float b, float a, int shadowBlend,
                              int options, float alpha, int mode);
/// As `skb_offscreen_end_shadow`, keeping the filtered result as a texture when not clipped.
int skb_offscreen_end_shadow_keep(skb_ctx *, float dx, float dy, float sigma, float r, float g, float b, float a, int shadowBlend,
                                  int options, float alpha, int mode, float *outX, float *outY, float *outW, float *outH);
/// Flushes the last opened offscreen surface and returns its underlying `id<MTLTexture>` (unretained) along with its
/// origin in root device pixels and pixel dimensions. Returns NULL when unavailable.
const void *skb_offscreen_texture(skb_ctx *, int *outX, int *outY, int *outW, int *outH);
/// Closes the last opened offscreen surface and draws `mtlTexture` (`id<MTLTexture>`, RGBA8 premul in `space`) in its
/// place, optionally clipped to (clipX, clipY, clipW, clipH) in local coordinates. When `mtlTexture` is NULL, draws the
/// offscreen unchanged if `keepFallback` is non-zero, or nothing otherwise.
void skb_offscreen_end_mtl(skb_ctx *, const void *mtlTexture, int space, int keepFallback,
                           float clipX, float clipY, float clipW, float clipH, float alpha, int mode);
/// As `skb_offscreen_end_mtl`, keeping the shader result as a reusable GPU texture when not clipped.
int skb_offscreen_end_mtl_keep(skb_ctx *, const void *mtlTexture, int space, int keepFallback,
                               float clipX, float clipY, float clipW, float clipH, float alpha, int mode,
                               float *outX, float *outY, float *outW, float *outH);
/// Computes the integer root device pixel bounds of the current path (expanded by `outset` local units) intersected
/// with the current device clip. Returns 0 when empty or too large.
int skb_path_device_bounds(skb_ctx *, float outset, int *outX, int *outY, int *outW, int *outH);
/// Sets `mtlTexture` (`id<MTLTexture>`, RGBA8 premul in `space`) placed at root device pixels (x, y, width, height) as
/// the current fill/stroke shader until `skb_shader_clear`. Returns 0 on failure.
int skb_shader_mtl(skb_ctx *, const void *mtlTexture, int x, int y, int width, int height, int space);
/// Opens a layer, up to skb_restore, that lets what is under it through as much as it is opaque: a mask.
void skb_mask_begin(skb_ctx *);
/// Clips, up to the restore, to what was drawn in the surface opened last: nothing outside of it, and inside as much as
/// it is opaque.
void skb_clip_mask_end(skb_ctx *);

/// The font of Skia for a CTFontRef, kept by its name and size; 0 when it has none.
int skb_font(skb_ctx *, const void *ctFont);
/// Draws `count` glyphs of a font from `skb_font` at `positions` (x, y pairs, y down) from x, y.
void skb_glyphs(skb_ctx *, int font, const uint16_t *glyphs, const double *positions, int count, float x, float y,
                float r, float g, float b, float a);

/// Fills the path with the color, or with the shader at the opacity `a`.
void skb_fill(skb_ctx *, int evenOdd, float r, float g, float b, float a);
/// cap and join: 0 butt or miter, 1 round, 2 square or bevel.
void skb_stroke(skb_ctx *, float width, int cap, int join, float miter, const float *dash, int dashCount, float phase,
                float r, float g, float b, float a);
void skb_rect(skb_ctx *, float x, float y, float w, float h, float r, float g, float b, float a);
void skb_oval(skb_ctx *, float x, float y, float w, float h, float r, float g, float b, float a);
void skb_line(skb_ctx *, float x0, float y0, float x1, float y1, float width, int cap, float r, float g, float b, float a);
void skb_clip(skb_ctx *, int evenOdd, int antialias);
void skb_clip_rect(skb_ctx *, float x, float y, float w, float h, int antialias);

/// One line of text whose box is x, y, w, h; align 0 leading, 1 center, 2 trailing. With no font name it is the
/// system's at `weight` (CoreText's, -1 to 1). Returns 0, drawing nothing, when the line does not fit the box.
int skb_text(skb_ctx *, const char *utf8, size_t length, const char *fontName, int monospaced, float size, float weight,
             int italic, float x, float y, float w, float h, int align, float r, float g, float b, float a);

/// A colored range of UTF-16 code units inside a DirectWrite text layout.
typedef struct skb_text_color_run {
    uint32_t location;
    uint32_t length;
    float r, g, b, a;
} skb_text_color_run;

/// Draws a DirectWrite `IDWriteTextLayout*` at (x, y) via Skia's DirectWrite glyph rasterizer, including bold/italic,
/// fallback faces, multiline, truncation, underlines, and strikethroughs. Returns 1 on success, 0 on failure or non-Windows.
int skb_draw_dwrite_layout(skb_ctx *, void *dwriteTextLayout, float x, float y,
                           float r, float g, float b, float a,
                           const skb_text_color_run *runs, int runCount);

/// Keeps premultiplied RGBA pixels as a texture; returns its number, or 0.
/// `space`, here and below: 0 sRGB, 1 Display P3.
int skb_image_make(skb_ctx *, const void *rgba, int width, int height, size_t rowBytes, int space);
/// As `skb_image_make`, for a picture that may be drawn smaller: it keeps its smaller sizes too.
int skb_picture_make(skb_ctx *, const void *rgba, int width, int height, size_t rowBytes, int space);
/// Draws a kept texture at a place in pixels of the surface, under the clip that is set.
void skb_image_draw(skb_ctx *, int image, float x, float y, float width, float height, float alpha);
/// Draws the pixels sx, sy, sw, sh of a kept texture (all of it when sw is 0) in the rectangle x, y, w, h of the
/// coordinates there are, under the clip that is set; quality 0 nearest, 1 low, 2 medium, 3 high. With tint alpha 0 or
/// more the texture is a stencil for that color; with tileW above 0 it repeats in tiles of tileW by tileH from x, y.
/// Draws a kept texture cut in nine in the rectangle x, y, w, h, in one go: its edges of left, top, right and bottom
/// pixels keep their size, and share the room when they do not fit; the middle stretches.
void skb_image_draw_nine(skb_ctx *, int image, int left, int top, int right, int bottom, float x, float y, float w,
                         float h, float alpha, int quality, float tintR, float tintG, float tintB, float tintA);
void skb_image_draw_part(skb_ctx *, int image, int sx, int sy, int sw, int sh, float x, float y, float w, float h,
                         float alpha, int quality, int antialias, float tintR, float tintG, float tintB, float tintA,
                         float tileW, float tileH);
void skb_image_free(skb_ctx *, int image);

#ifdef __cplusplus
}
#endif
