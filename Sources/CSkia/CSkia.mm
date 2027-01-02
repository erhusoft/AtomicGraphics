// Drawing with Skia on the GPU of the Mac, through Metal. Built without Skia, every function does nothing.
#include "CSkia.h"

#if __has_include("include/core/SkCanvas.h")
#import <Metal/Metal.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/CAMetalLayer.h>
#include "include/core/SkCanvas.h"
#include "include/core/SkColorFilter.h"
#include "include/core/SkColorSpace.h"
#include "include/core/SkFont.h"
#include "include/core/SkFontMetrics.h"
#include "include/core/SkImage.h"
#include "include/core/SkPaint.h"
#include "include/core/SkPathBuilder.h"
#include "include/core/SkSurface.h"
#include "include/core/SkTypeface.h"
#include "include/effects/SkDashPathEffect.h"
#include "include/effects/SkGradient.h"
#include "include/effects/SkImageFilters.h"
#include "include/effects/SkRuntimeEffect.h"
#include "include/gpu/ganesh/GrBackendSurface.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/SkImageGanesh.h"
#include "include/gpu/ganesh/SkSurfaceGanesh.h"
#include "include/gpu/ganesh/mtl/GrMtlBackendContext.h"
#include "include/gpu/ganesh/mtl/GrMtlBackendSurface.h"
#include "include/gpu/ganesh/mtl/GrMtlDirectContext.h"
#include "include/gpu/ganesh/mtl/GrMtlTypes.h"
#include "include/ports/SkTypeface_mac.h"
#include <map>
#include <string>
#include <vector>

/// A line of text set by CoreText, as Skia draws it: each run in its font, glyph by glyph.
/// Letters smoothed as CoreGraphics smooths them, which makes their strokes a little heavier: Skia asks CoreText for
/// them so when the pixels have an order. It is gray, as macOS smooths them now.
static const SkSurfaceProps lcdProps(0, kRGB_H_SkPixelGeometry);

struct SetLine {
    struct Run {
        sk_sp<SkTypeface> face;
        float size;
        std::vector<SkGlyphID> glyphs;
        std::vector<SkPoint> positions;
    };
    float width = 0, ascent = 0;
    std::vector<Run> runs;
};

/// A way of mixing of CoreGraphics that the usual rule has otherwise: the mixed color of each part is not held between
/// black and white before it is mixed by how opaque the two are, so translucent colors burn darker and dodge lighter.
static sk_sp<SkBlender> unheld(const char *mixed) {
    SkString sksl;
    sksl.printf(R"(
        float mixed(float cs, float cb) { %s }
        half4 main(half4 src, half4 dst) {
            float sa = src.a, da = dst.a, ra = sa + da * (1 - sa);
            float3 cs = sa > 0 ? float3(src.rgb) / sa : float3(0);
            float3 cb = da > 0 ? float3(dst.rgb) / da : float3(0);
            float3 m = float3(mixed(cs.r, cb.r), mixed(cs.g, cb.g), mixed(cs.b, cb.b));
            float3 r = float3(src.rgb) * (1 - da) + float3(dst.rgb) * (1 - sa) + sa * da * m;
            return half4(half3(clamp(r, 0, ra)), half(ra));
        }
    )", mixed);
    auto [effect, error] = SkRuntimeEffect::MakeForBlender(sksl);
    return effect ? effect->makeBlender(nullptr) : nullptr;
}

static sk_sp<SkBlender> burn() {
    static sk_sp<SkBlender> made = unheld("return cb >= 1 ? 1 : cs <= 0 ? -100000 : 1 - (1 - cb) / cs;");
    return made;
}

static sk_sp<SkBlender> dodge() {
    static sk_sp<SkBlender> made = unheld("return cb <= 0 ? 0 : cs >= 1 ? 100000 : cb / (1 - cs);");
    return made;
}

/// Plus darker, which Skia does not have, as CoreGraphics mixes it: as opaque as the two added, and darker by how far
/// each is from white.
static sk_sp<SkBlender> darker() {
    static sk_sp<SkBlender> made = [] {
        auto [effect, error] = SkRuntimeEffect::MakeForBlender(SkString(R"(
            half4 main(half4 src, half4 dst) {
                half ra = min(1, src.a + dst.a);
                return half4(max(half3(0), ra - (src.a - src.rgb) - (dst.a - dst.rgb)), ra);
            }
        )"));
        return effect ? effect->makeBlender(nullptr) : nullptr;
    }();
    return made;
}

/// The number of plus darker, past those of SkBlendMode.
static const int plusDarker = 100;

static int blendMode(int mode) {
    return (mode >= 0 && mode <= (int)SkBlendMode::kLastMode) || mode == plusDarker ? mode : (int)SkBlendMode::kSrcOver;
}

/// Makes `p` mix by `mode`, as CoreGraphics mixes.
static void mix(SkPaint &p, int mode) {
    if (mode == (int)SkBlendMode::kColorBurn && burn()) p.setBlender(burn());
    else if (mode == (int)SkBlendMode::kColorDodge && dodge()) p.setBlender(dodge());
    else if (mode == plusDarker && darker()) p.setBlender(darker());
    else p.setBlendMode((SkBlendMode)blendMode(mode == plusDarker ? 3 : mode));
}

struct skb_ctx {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    sk_sp<GrDirectContext> context;
    sk_sp<SkSurface> surface;
    SkCanvas *canvas = nullptr;
    SkPathBuilder path;
    std::map<std::string, sk_sp<SkTypeface>> faces;
    /// The fonts given out by `skb_font`, from 1, and their keys.
    std::vector<SkFont> fonts;
    std::map<std::string, int> fontIDs;
    std::map<std::string, SetLine> lines;
    sk_sp<SkShader> shader;
    /// How what is drawn mixes with what is behind it.
    int mode = (int)SkBlendMode::kSrcOver;
    /// The surfaces of their own that are open, the last one drawn in, with the canvas each was opened over and where
    /// it goes in the pixels of that one.
    struct Offscreen {
        sk_sp<SkSurface> surface;
        SkCanvas *parent;
        int x, y;
        bool clipped;
    };
    std::vector<Offscreen> offscreens;
    /// Where the surface drawn in is in the pixels of the one shown.
    int offsetX = 0, offsetY = 0;
    std::map<int, sk_sp<SkImage>> images;
    std::map<int, sk_sp<SkSurface>> backs;
    int nextBack = 1;
    int nextImage = 1;
    id<CAMetalDrawable> drawable;
    int width, height;
};

extern "C" skb_ctx *skb_create(int width, int height, int msaa) {
    auto *s = new skb_ctx();
    s->width = width; s->height = height;
    s->device = MTLCreateSystemDefaultDevice();
    s->queue = [s->device newCommandQueue];
    GrMtlBackendContext backend = {};
    backend.fDevice.retain((__bridge GrMTLHandle)s->device);
    backend.fQueue.retain((__bridge GrMTLHandle)s->queue);
    s->context = GrDirectContexts::MakeMetal(backend);
    if (!s->context) { delete s; return nullptr; }
    SkImageInfo info = SkImageInfo::Make(width, height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB());
    s->surface = SkSurfaces::RenderTarget(s->context.get(), skgpu::Budgeted::kNo, info, msaa, kTopLeft_GrSurfaceOrigin, &lcdProps);
    if (!s->surface) { delete s; return nullptr; }
    s->canvas = s->surface->getCanvas();
    return s;
}

extern "C" void skb_destroy(skb_ctx *s) { delete s; }

extern "C" int skb_available(void) { return 1; }

extern "C" void skb_begin(skb_ctx *s, double scale, float r, float g, float b, float a) {
    s->canvas->restoreToCount(1);
    s->canvas->resetMatrix();
    s->canvas->clear(SkColor4f{r, g, b, a});
    s->canvas->scale(scale, scale);
}
/// The color space `space` names: 0 sRGB, 1 Display P3.
static sk_sp<SkColorSpace> colorSpace(int space) {
    static sk_sp<SkColorSpace> p3 = SkColorSpace::MakeRGB(SkNamedTransferFn::kSRGB, SkNamedGamut::kDisplayP3);
    return space == 1 ? p3 : SkColorSpace::MakeSRGB();
}

extern "C" int skb_back_make(skb_ctx *s, int width, int height, int space) {
    SkImageInfo info = SkImageInfo::Make(width, height, kBGRA_8888_SkColorType, kPremul_SkAlphaType, colorSpace(space));
    sk_sp<SkSurface> made = SkSurfaces::RenderTarget(s->context.get(), skgpu::Budgeted::kYes, info, 1,
                                                     kTopLeft_GrSurfaceOrigin, &lcdProps);
    if (!made) return 0;
    made->getCanvas()->clear(SK_ColorTRANSPARENT);
    int id = s->nextBack++;
    s->backs[id] = made;
    return id;
}

extern "C" void skb_back_free(skb_ctx *s, int back) { s->backs.erase(back); }

extern "C" int skb_back_scroll(skb_ctx *s, int back, int x, int y, int w, int h, int dx, int dy) {
    if (w <= 0 || h <= 0 || (dx == 0 && dy == 0)) return 0;
    auto found = s->backs.find(back);
    if (found == s->backs.end()) return 0;
    sk_sp<SkSurface> surface = found->second;
    SkIRect bounds = SkIRect::MakeWH(surface->width(), surface->height());
    SkIRect src = SkIRect::MakeXYWH(x, y, w, h);
    if (!src.intersect(bounds) || src.isEmpty()) return 0;
    sk_sp<SkImage> copy = surface->makeImageSnapshot(src);
    if (!copy) return 0;
    SkCanvas *c = surface->getCanvas();
    c->save();
    c->resetMatrix();
    c->clipIRect(bounds);
    SkPaint p;
    p.setBlendMode(SkBlendMode::kSrc);
    c->drawImage(copy, src.x() + dx, src.y() + dy, SkSamplingOptions(), &p);
    c->restore();
    return 1;
}

extern "C" int skb_back_begin(skb_ctx *s, int back, double scale) {
    auto found = s->backs.find(back);
    if (found == s->backs.end()) return 0;
    s->surface = found->second;
    s->canvas = s->surface->getCanvas();
    s->canvas->restoreToCount(1);
    s->canvas->resetMatrix();
    s->canvas->scale(scale, scale);
    return 1;
}

extern "C" int skb_back_show(skb_ctx *s, int back, void *metalLayer, void *bgra, size_t rowBytes) {
    s->canvas = nullptr;
    s->surface.reset();
    auto found = s->backs.find(back);
    if (found == s->backs.end()) return 0;
    CAMetalLayer *layer = (__bridge CAMetalLayer *)metalLayer;
    id<CAMetalDrawable> drawable = [layer nextDrawable];
    if (!drawable) {
        s->context->flushAndSubmit(found->second.get(), GrSyncCpu::kNo);
        return 0;
    }
    GrMtlTextureInfo info;
    info.fTexture.retain((__bridge GrMTLHandle)drawable.texture);
    GrBackendRenderTarget target = GrBackendRenderTargets::MakeMtl((int)drawable.texture.width, (int)drawable.texture.height, info);
    sk_sp<SkSurface> shown = SkSurfaces::WrapBackendRenderTarget(s->context.get(), target, kTopLeft_GrSurfaceOrigin,
                                                                 kBGRA_8888_SkColorType, found->second->imageInfo().refColorSpace(),
                                                                 &lcdProps);
    if (!shown) return 0;
    SkPaint copy;
    copy.setBlendMode(SkBlendMode::kSrc);
    found->second->draw(shown->getCanvas(), 0, 0, SkSamplingOptions(), &copy);
    s->context->flushAndSubmit(shown.get(), bgra ? GrSyncCpu::kYes : GrSyncCpu::kNo);
    if (bgra) {
        id<MTLTexture> texture = drawable.texture;
        [texture getBytes:bgra bytesPerRow:rowBytes fromRegion:MTLRegionMake2D(0, 0, texture.width, texture.height) mipmapLevel:0];
    }
    id<MTLCommandBuffer> buffer = [s->queue commandBuffer];
    [buffer presentDrawable:drawable];
    [buffer commit];
    return 1;
}

extern "C" int skb_back_read(skb_ctx *s, int back, void *rgba, size_t rowBytes) {
    auto found = s->backs.find(back);
    if (found == s->backs.end() || !rgba) return 0;
    SkSurface *surface = found->second.get();
    s->context->flushAndSubmit(surface, GrSyncCpu::kYes);
    SkImageInfo info = SkImageInfo::Make(surface->width(), surface->height(), kRGBA_8888_SkColorType, kPremul_SkAlphaType,
                                         surface->imageInfo().refColorSpace());
    return surface->readPixels(info, rgba, rowBytes, 0, 0) ? 1 : 0;
}

extern "C" void skb_clear(skb_ctx *s) { s->canvas->clear(SK_ColorTRANSPARENT); }
extern "C" int skb_save_count(skb_ctx *s) { return s->canvas->getSaveCount(); }
extern "C" void skb_restore_to(skb_ctx *s, int count) { s->canvas->restoreToCount(count); }

extern "C" void skb_save(skb_ctx *s) { s->canvas->save(); }
extern "C" void skb_restore(skb_ctx *s) { if (s->canvas->getSaveCount() > 1) s->canvas->restore(); }
extern "C" void skb_save_layer(skb_ctx *s, float alpha, float x, float y, float w, float h) {
    SkRect bounds = SkRect::MakeXYWH(x, y, w, h);
    SkPaint p;
    p.setAlphaf(alpha);
    mix(p, s->mode);
    s->canvas->saveLayer(w > 0 && h > 0 ? &bounds : nullptr, &p);
}
extern "C" void skb_concat(skb_ctx *s, double a, double b, double c, double d, double tx, double ty) {
    s->canvas->concat(SkMatrix::MakeAll(a, c, tx, b, d, ty, 0, 0, 1));
}
extern "C" void skb_path_reset(skb_ctx *s) { s->path.reset(); }
extern "C" void skb_path_move(skb_ctx *s, float x, float y) { s->path.moveTo(x, y); }
extern "C" void skb_path_line(skb_ctx *s, float x, float y) { s->path.lineTo(x, y); }
extern "C" void skb_path_quad(skb_ctx *s, float cx, float cy, float x, float y) { s->path.quadTo(cx, cy, x, y); }
extern "C" void skb_path_cubic(skb_ctx *s, float a, float b, float c, float d, float x, float y) { s->path.cubicTo(a, b, c, d, x, y); }
extern "C" void skb_path_close(skb_ctx *s) { s->path.close(); }
extern "C" void skb_path_oval(skb_ctx *s, float x, float y, float w, float h) { s->path.addOval(SkRect::MakeXYWH(x, y, w, h)); }

static SkPaint paint(skb_ctx *s, float r, float g, float b, float a) {
    SkPaint p(SkColor4f{r, g, b, a});
    p.setAntiAlias(true);
    mix(p, s->mode);
    return p;
}

/// The color, or the shader that is set at the opacity `a`.
static SkPaint painting(skb_ctx *s, float r, float g, float b, float a) {
    SkPaint p = paint(s, r, g, b, a);
    if (s->shader) {
        p.setColor4f(SkColor4f{0, 0, 0, a});
        p.setShader(s->shader);
    }
    return p;
}

extern "C" void skb_paint_in(skb_ctx *s, int isIn) { s->mode = int(isIn ? SkBlendMode::kSrcIn : SkBlendMode::kSrcOver); }

extern "C" void skb_blend(skb_ctx *s, int mode) {
    s->mode = blendMode(mode);
}

extern "C" void skb_save_layer_blend(skb_ctx *s, float alpha, int mode) {
    SkPaint p;
    p.setAlphaf(alpha);
    mix(p, blendMode(mode));
    s->canvas->saveLayer(nullptr, &p);
}

extern "C" int skb_offscreen_begin(skb_ctx *s, float x, float y, float w, float h, float spread, int clips) {
    SkMatrix total = s->canvas->getTotalMatrix();
    SkRect visible = SkRect::Make(s->canvas->getDeviceClipBounds()).makeOutset(spread, spread);
    SkIRect visiblePixels = visible.roundOut();
    SkIRect devicePixels = total.mapRect(SkRect::MakeXYWH(x, y, w, h)).makeOutset(spread, spread).roundOut();
    SkIRect pixels = clips == 2 ? visiblePixels : devicePixels;
    bool clipped = clips == 2;
    if (clips == 1) {
        if (!visiblePixels.contains(devicePixels)) clipped = true;
        if (!pixels.intersect(visiblePixels)) { pixels = SkIRect::MakeXYWH(-1, -1, 1, 1); clipped = true; }
    }
    // What is not seen goes to a pixel outside of the target.
    if (pixels.isEmpty() || pixels.width() > 16384 || pixels.height() > 16384) {
        pixels = SkIRect::MakeXYWH(-1, -1, 1, 1);
        clipped = true;
    }
    sk_sp<SkSurface> made = s->canvas->makeSurface(s->canvas->imageInfo().makeWH(pixels.width(), pixels.height()), &lcdProps);
    if (!made) return 0;
    made->getCanvas()->clear(SK_ColorTRANSPARENT);
    SkMatrix placed = SkMatrix::Translate(-pixels.x(), -pixels.y());
    placed.preConcat(total);
    made->getCanvas()->setMatrix(placed);
    s->offscreens.push_back({made, s->canvas, pixels.x(), pixels.y(), clipped});
    s->canvas = made->getCanvas();
    s->offsetX += pixels.x();
    s->offsetY += pixels.y();
    return 1;
}

static int keepImage(skb_ctx *s, sk_sp<SkImage> image, int x, int y, float *outX, float *outY, float *outW, float *outH) {
    if (!image) return 0;
    int id = s->nextImage++;
    s->images[id] = image;
    if (outX) *outX = (float)(x + s->offsetX);
    if (outY) *outY = (float)(y + s->offsetY);
    if (outW) *outW = (float)image->width();
    if (outH) *outH = (float)image->height();
    return id;
}

static void drawResult(skb_ctx *s, sk_sp<SkImage> image, int x, int y, float alpha, int mode) {
    SkPaint p;
    p.setAlphaf(alpha);
    mix(p, blendMode(mode));
    s->canvas->save();
    s->canvas->resetMatrix();
    s->canvas->drawImage(image, x, y, SkSamplingOptions(), &p);
    s->canvas->restore();
}

extern "C" int skb_offscreen_end_keep(skb_ctx *s, float sigma, const float *matrix, float alpha, int mode,
                                      float *outX, float *outY, float *outW, float *outH) {
    if (s->offscreens.empty()) return 0;
    skb_ctx::Offscreen open = s->offscreens.back();
    s->offscreens.pop_back();
    sk_sp<SkImage> drawn = open.surface->makeImageSnapshot();
    s->canvas = open.parent;
    s->offsetX -= open.x;
    s->offsetY -= open.y;
    if (!drawn) return 0;
    if (open.clipped || (!outX && !outY)) {
        SkPaint p;
        p.setAlphaf(alpha);
        mix(p, blendMode(mode));
        SkRect area = SkRect::MakeXYWH(open.x, open.y, drawn->width(), drawn->height());
        if (sigma > 0) p.setImageFilter(SkImageFilters::Blur(sigma, sigma, SkTileMode::kDecal, nullptr, area));
        if (matrix) p.setColorFilter(SkColorFilters::Matrix(matrix));
        s->canvas->save();
        s->canvas->resetMatrix();
        s->canvas->drawImage(drawn, open.x, open.y, SkSamplingOptions(), &p);
        s->canvas->restore();
        return 0;
    }
    sk_sp<SkImage> result = drawn;
    if (sigma > 0 || matrix) {
        sk_sp<SkSurface> filtered = open.surface->makeSurface(open.surface->imageInfo());
        if (!filtered) {
            SkPaint p;
            p.setAlphaf(alpha);
            mix(p, blendMode(mode));
            SkRect area = SkRect::MakeXYWH(open.x, open.y, drawn->width(), drawn->height());
            if (sigma > 0) p.setImageFilter(SkImageFilters::Blur(sigma, sigma, SkTileMode::kDecal, nullptr, area));
            if (matrix) p.setColorFilter(SkColorFilters::Matrix(matrix));
            s->canvas->save();
            s->canvas->resetMatrix();
            s->canvas->drawImage(drawn, open.x, open.y, SkSamplingOptions(), &p);
            s->canvas->restore();
            return 0;
        }
        filtered->getCanvas()->clear(SK_ColorTRANSPARENT);
        SkPaint fp;
        SkRect area = SkRect::MakeWH(drawn->width(), drawn->height());
        if (sigma > 0) fp.setImageFilter(SkImageFilters::Blur(sigma, sigma, SkTileMode::kDecal, nullptr, area));
        if (matrix) fp.setColorFilter(SkColorFilters::Matrix(matrix));
        filtered->getCanvas()->drawImage(drawn, 0, 0, SkSamplingOptions(), &fp);
        result = filtered->makeImageSnapshot();
    }
    if (!result) return 0;
    drawResult(s, result, open.x, open.y, alpha, mode);
    return keepImage(s, result, open.x, open.y, outX, outY, outW, outH);
}

extern "C" void skb_offscreen_end(skb_ctx *s, float sigma, const float *matrix, float alpha, int mode) {
    skb_offscreen_end_keep(s, sigma, matrix, alpha, mode, nullptr, nullptr, nullptr, nullptr);
}

static sk_sp<SkRuntimeEffect> thresholdEffect() {
    static sk_sp<SkRuntimeEffect> made = [] {
        auto [effect, error] = SkRuntimeEffect::MakeForShader(SkString(R"(
            uniform shader child;
            uniform float low;
            uniform float high;
            float part(float d, float c) {
                return c > 0 ? clamp(d / c + 0.5, 0.0, 1.0) : (d >= 0 ? 1.0 : 0.0);
            }
            half4 main(float2 coord) {
                float2 p = floor(coord);
                float2 q = floor(p * 0.5) * 2.0;
                float a = child.eval(p + 0.5).a;
                float aL = child.eval(float2(q.x, p.y) + 0.5).a;
                float aR = child.eval(float2(q.x + 1.0, p.y) + 0.5).a;
                float aT = child.eval(float2(p.x, q.y) + 0.5).a;
                float aB = child.eval(float2(p.x, q.y + 1.0) + 0.5).a;
                float change = abs(aR - aL) + abs(aB - aT);
                float shown = min(part(a - low, change), high >= 1.0 ? 1.0 : part(high - a, change));
                return half4(half(shown));
            }
        )"));
        return effect;
    }();
    return made;
}

extern "C" int skb_offscreen_end_threshold_keep(skb_ctx *s, float low, float high, float r, float g, float b, float a,
                                                float alpha, int mode, float *outX, float *outY, float *outW, float *outH) {
    if (s->offscreens.empty()) return 0;
    skb_ctx::Offscreen open = s->offscreens.back();
    s->offscreens.pop_back();
    sk_sp<SkImage> drawn = open.surface->makeImageSnapshot();
    s->canvas = open.parent;
    s->offsetX -= open.x;
    s->offsetY -= open.y;
    sk_sp<SkRuntimeEffect> effect = thresholdEffect();
    if (!drawn || !effect) return 0;
    SkRuntimeShaderBuilder builder(effect);
    builder.child("child") = drawn->makeShader(SkTileMode::kClamp, SkTileMode::kClamp, SkSamplingOptions(SkFilterMode::kNearest));
    builder.uniform("low") = low;
    builder.uniform("high") = high;
    sk_sp<SkShader> shader = builder.makeShader();
    if (!shader) return 0;
    sk_sp<SkColorFilter> tint = SkColorFilters::Blend(SkColor4f{r, g, b, a}, SkColorSpace::MakeSRGB(), SkBlendMode::kSrcIn);
    if (!open.clipped && (outX || outY)) {
        if (sk_sp<SkSurface> filtered = open.surface->makeSurface(open.surface->imageInfo())) {
            filtered->getCanvas()->clear(SK_ColorTRANSPARENT);
            SkPaint fp;
            fp.setShader(shader);
            fp.setColorFilter(tint);
            filtered->getCanvas()->drawRect(SkRect::MakeWH(drawn->width(), drawn->height()), fp);
            if (sk_sp<SkImage> result = filtered->makeImageSnapshot()) {
                drawResult(s, result, open.x, open.y, alpha, mode);
                return keepImage(s, result, open.x, open.y, outX, outY, outW, outH);
            }
        }
    }
    SkPaint p;
    p.setAlphaf(alpha);
    mix(p, blendMode(mode));
    p.setShader(shader);
    p.setColorFilter(tint);
    s->canvas->save();
    s->canvas->resetMatrix();
    s->canvas->translate(open.x, open.y);
    s->canvas->drawRect(SkRect::MakeWH(drawn->width(), drawn->height()), p);
    s->canvas->restore();
    return 0;
}

extern "C" void skb_offscreen_end_threshold(skb_ctx *s, float low, float high, float r, float g, float b, float a, float alpha,
                                            int mode) {
    skb_offscreen_end_threshold_keep(s, low, high, r, g, b, a, alpha, mode, nullptr, nullptr, nullptr, nullptr);
}

extern "C" int skb_offscreen_end_shadow_keep(skb_ctx *s, float dx, float dy, float sigma, float r, float g, float b, float a,
                                             int shadowBlend, int options, float alpha, int mode,
                                             float *outX, float *outY, float *outW, float *outH) {
    if (s->offscreens.empty()) return 0;
    skb_ctx::Offscreen open = s->offscreens.back();
    s->offscreens.pop_back();
    sk_sp<SkImage> drawn = open.surface->makeImageSnapshot();
    s->canvas = open.parent;
    s->offsetX -= open.x;
    s->offsetY -= open.y;
    if (!drawn) return 0;
    bool above = (options & 1) != 0, only = (options & 2) != 0, inverted = (options & 4) != 0;
    SkRect rect = SkRect::MakeWH(drawn->width(), drawn->height());
    sk_sp<SkColorFilter> tint = SkColorFilters::Blend(SkColor4f{r, g, b, a}, SkColorSpace::MakeSRGB(),
                                                      inverted ? SkBlendMode::kSrcOut : SkBlendMode::kSrcIn);
    sk_sp<SkImageFilter> cast = SkImageFilters::ColorFilter(tint, nullptr);
    if (inverted) cast = SkImageFilters::Crop(rect, SkTileMode::kClamp, cast);
    if (sigma > 0) cast = SkImageFilters::Blur(sigma, sigma, inverted ? SkTileMode::kClamp : SkTileMode::kDecal, cast);
    if (dx != 0 || dy != 0) cast = SkImageFilters::Offset(dx, dy, cast);
    cast = SkImageFilters::Crop(rect, SkTileMode::kDecal, cast);
    if (!open.clipped && (outX || outY)) {
        if (sk_sp<SkSurface> filtered = open.surface->makeSurface(open.surface->imageInfo())) {
            SkCanvas *fc = filtered->getCanvas();
            fc->clear(SK_ColorTRANSPARENT);
            SkPaint sp;
            sp.setImageFilter(cast);
            if (only) {
                fc->drawImage(drawn, 0, 0, SkSamplingOptions(), &sp);
            } else if (above) {
                fc->drawImage(drawn, 0, 0, SkSamplingOptions(), nullptr);
                mix(sp, blendMode(shadowBlend));
                fc->drawImage(drawn, 0, 0, SkSamplingOptions(), &sp);
            } else {
                fc->drawImage(drawn, 0, 0, SkSamplingOptions(), &sp);
                fc->drawImage(drawn, 0, 0, SkSamplingOptions(), nullptr);
            }
            if (sk_sp<SkImage> result = filtered->makeImageSnapshot()) {
                drawResult(s, result, open.x, open.y, alpha, mode);
                return keepImage(s, result, open.x, open.y, outX, outY, outW, outH);
            }
        }
    }
    s->canvas->save();
    s->canvas->resetMatrix();
    s->canvas->translate(open.x, open.y);
    int outerMode = blendMode(mode);
    if (only) {
        SkPaint p;
        p.setAlphaf(alpha);
        mix(p, outerMode);
        p.setImageFilter(cast);
        s->canvas->drawImage(drawn, 0, 0, SkSamplingOptions(), &p);
    } else {
        bool layered = alpha < 1 || outerMode != (int)SkBlendMode::kSrcOver || above;
        if (layered) {
            SkPaint group;
            group.setAlphaf(alpha);
            mix(group, outerMode);
            s->canvas->saveLayer(&rect, &group);
        }
        SkPaint shadowPaint;
        shadowPaint.setImageFilter(cast);
        if (above) {
            s->canvas->drawImage(drawn, 0, 0, SkSamplingOptions(), nullptr);
            mix(shadowPaint, blendMode(shadowBlend));
            s->canvas->drawImage(drawn, 0, 0, SkSamplingOptions(), &shadowPaint);
        } else {
            s->canvas->drawImage(drawn, 0, 0, SkSamplingOptions(), &shadowPaint);
            s->canvas->drawImage(drawn, 0, 0, SkSamplingOptions(), nullptr);
        }
        if (layered) s->canvas->restore();
    }
    s->canvas->restore();
    return 0;
}

extern "C" void skb_offscreen_end_shadow(skb_ctx *s, float dx, float dy, float sigma, float r, float g, float b, float a,
                                         int shadowBlend, int options, float alpha, int mode) {
    skb_offscreen_end_shadow_keep(s, dx, dy, sigma, r, g, b, a, shadowBlend, options, alpha, mode, nullptr, nullptr, nullptr, nullptr);
}

static sk_sp<SkImage> borrowMtlTexture(skb_ctx *s, const void *mtlTexture, int width, int height, int space) {
    if (!mtlTexture || width <= 0 || height <= 0) return nullptr;
    id<MTLTexture> texture = (__bridge id<MTLTexture>)mtlTexture;
    GrMtlTextureInfo info;
    info.fTexture.retain((__bridge GrMTLHandle)texture);
    GrBackendTexture backend = GrBackendTextures::MakeMtl(width, height, skgpu::Mipmapped::kNo, info);
    void *retained = (__bridge_retained void *)texture;
    auto release = [](SkImages::ReleaseContext ctx) { CFRelease(ctx); };
    sk_sp<SkImage> image = SkImages::BorrowTextureFrom(
        s->context.get(), backend, kTopLeft_GrSurfaceOrigin,
        kRGBA_8888_SkColorType, kPremul_SkAlphaType, colorSpace(space),
        release, retained);
    if (!image) CFRelease(retained);
    return image;
}

extern "C" const void *skb_offscreen_texture(skb_ctx *s, int *outX, int *outY, int *outW, int *outH) {
    if (s->offscreens.empty()) return nullptr;
    skb_ctx::Offscreen &open = s->offscreens.back();
    s->context->flushAndSubmit(open.surface.get(), GrSyncCpu::kNo);
    GrBackendTexture backend = SkSurfaces::GetBackendTexture(open.surface.get(), SkSurfaces::BackendHandleAccess::kFlushRead);
    GrMtlTextureInfo info;
    if (!backend.isValid() || !GrBackendTextures::GetMtlTextureInfo(backend, &info)) return nullptr;
    id<MTLTexture> texture = (__bridge id<MTLTexture>)info.fTexture.get();
    if (!texture) return nullptr;
    if (outX) *outX = s->offsetX;
    if (outY) *outY = s->offsetY;
    if (outW) *outW = open.surface->width();
    if (outH) *outH = open.surface->height();
    return (__bridge const void *)texture;
}

extern "C" int skb_offscreen_end_mtl_keep(skb_ctx *s, const void *mtlTexture, int space, int keepFallback,
                                          float clipX, float clipY, float clipW, float clipH, float alpha, int mode,
                                          float *outX, float *outY, float *outW, float *outH) {
    if (s->offscreens.empty()) return 0;
    skb_ctx::Offscreen open = s->offscreens.back();
    s->offscreens.pop_back();
    s->canvas = open.parent;
    s->offsetX -= open.x;
    s->offsetY -= open.y;
    sk_sp<SkImage> image;
    if (mtlTexture) {
        image = borrowMtlTexture(s, mtlTexture, open.surface->width(), open.surface->height(), space);
    } else if (keepFallback) {
        image = open.surface->makeImageSnapshot();
    }
    if (!image) return 0;
    SkPaint p;
    p.setAlphaf(alpha);
    mix(p, blendMode(mode));
    s->canvas->save();
    if (mtlTexture && clipW > 0 && clipH > 0) {
        s->canvas->clipRect(SkRect::MakeXYWH(clipX, clipY, clipW, clipH), true);
    }
    s->canvas->resetMatrix();
    s->canvas->drawImage(image, open.x, open.y, SkSamplingOptions(), &p);
    s->canvas->restore();
    if (!open.clipped && mtlTexture && (outX || outY)) {
        // Only cache when the local clip does not cut inside the offscreen texture.
        if (clipW <= 0 || clipH <= 0) {
            return keepImage(s, image, open.x, open.y, outX, outY, outW, outH);
        }
        SkRect clippedDevice = s->canvas->getTotalMatrix().mapRect(SkRect::MakeXYWH(clipX, clipY, clipW, clipH));
        SkRect texDevice = SkRect::MakeXYWH(open.x, open.y, image->width(), image->height());
        if (clippedDevice.contains(texDevice)) {
            return keepImage(s, image, open.x, open.y, outX, outY, outW, outH);
        }
        // Clip into a cropped GPU image so cached reuse stays clipped to `bounds + reach`.
        if (sk_sp<SkSurface> cropped = open.surface->makeSurface(open.surface->imageInfo())) {
            SkCanvas *cc = cropped->getCanvas();
            cc->clear(SK_ColorTRANSPARENT);
            cc->save();
            cc->translate(-open.x, -open.y);
            cc->concat(s->canvas->getTotalMatrix());
            cc->clipRect(SkRect::MakeXYWH(clipX, clipY, clipW, clipH), true);
            cc->resetMatrix();
            cc->drawImage(image, 0, 0, SkSamplingOptions(), nullptr);
            cc->restore();
            if (sk_sp<SkImage> kept = cropped->makeImageSnapshot()) {
                return keepImage(s, kept, open.x, open.y, outX, outY, outW, outH);
            }
        }
    }
    return 0;
}

extern "C" void skb_offscreen_end_mtl(skb_ctx *s, const void *mtlTexture, int space, int keepFallback,
                                      float clipX, float clipY, float clipW, float clipH, float alpha, int mode) {
    skb_offscreen_end_mtl_keep(s, mtlTexture, space, keepFallback, clipX, clipY, clipW, clipH, alpha, mode,
                               nullptr, nullptr, nullptr, nullptr);
}

extern "C" int skb_path_device_bounds(skb_ctx *s, float outset, int *outX, int *outY, int *outW, int *outH) {
    SkRect local = s->path.computeBounds();
    if (outset > 0) local.outset(outset, outset);
    SkIRect device = s->canvas->getTotalMatrix().mapRect(local).roundOut();
    SkIRect clip = s->canvas->getDeviceClipBounds();
    if (!device.intersect(clip) || device.isEmpty() || device.width() > 16384 || device.height() > 16384) return 0;
    if (outX) *outX = device.x() + s->offsetX;
    if (outY) *outY = device.y() + s->offsetY;
    if (outW) *outW = device.width();
    if (outH) *outH = device.height();
    return 1;
}

extern "C" int skb_shader_mtl(skb_ctx *s, const void *mtlTexture, int x, int y, int width, int height, int space) {
    sk_sp<SkImage> image = borrowMtlTexture(s, mtlTexture, width, height, space);
    if (!image) return 0;
    SkMatrix inverse;
    if (!s->canvas->getTotalMatrix().invert(&inverse)) return 0;
    SkMatrix local = SkMatrix::Concat(inverse, SkMatrix::Translate((float)(x - s->offsetX), (float)(y - s->offsetY)));
    s->shader = image->makeShader(SkTileMode::kClamp, SkTileMode::kClamp, SkSamplingOptions(SkFilterMode::kNearest), local);
    return s->shader ? 1 : 0;
}

extern "C" void skb_offscreen_end_projected(skb_ctx *s, const double *affine, double xPerspective, double yPerspective,
                                            double depth, double originX, double originY, float alpha, int mode) {
    if (s->offscreens.empty()) return;
    skb_ctx::Offscreen open = s->offscreens.back();
    s->offscreens.pop_back();
    sk_sp<SkImage> drawn = open.surface->makeImageSnapshot();
    s->canvas = open.parent;
    s->offsetX -= open.x;
    s->offsetY -= open.y;
    if (!drawn) return;
    // Each corner of the pixels drawn goes where the projection takes it, in the coordinates it was drawn in.
    SkMatrix total = s->canvas->getTotalMatrix(), inverse;
    if (!total.invert(&inverse)) return;
    float w = drawn->width(), h = drawn->height();
    SkPoint from[4] = {{0, 0}, {w, 0}, {w, h}, {0, h}}, to[4];
    for (int i = 0; i < 4; i++) {
        SkPoint local = inverse.mapPoint({from[i].fX + open.x, from[i].fY + open.y});
        double x = local.fX - originX, y = local.fY - originY;
        double d = x * xPerspective + y * yPerspective + depth;
        if (d <= 0.001) return;
        SkPoint projected = {float((affine[0] * x + affine[2] * y + affine[4]) / d + originX),
                             float((affine[1] * x + affine[3] * y + affine[5]) / d + originY)};
        to[i] = total.mapPoint(projected);
        if (!std::isfinite(to[i].fX) || !std::isfinite(to[i].fY)) return;
    }
    SkMatrix warp;
    if (!warp.setPolyToPoly(SkSpan<const SkPoint>(from, 4), SkSpan<const SkPoint>(to, 4))) return;
    SkPaint p;
    p.setAlphaf(alpha);
    mix(p, blendMode(mode));
    s->canvas->save();
    s->canvas->resetMatrix();
    s->canvas->concat(warp);
    s->canvas->drawImage(drawn, 0, 0, SkSamplingOptions(SkFilterMode::kLinear), &p);
    s->canvas->restore();
}

extern "C" void skb_clip_mask_end(skb_ctx *s) {
    if (s->offscreens.empty()) return;
    skb_ctx::Offscreen open = s->offscreens.back();
    s->offscreens.pop_back();
    sk_sp<SkImage> drawn = open.surface->makeImageSnapshot();
    s->canvas = open.parent;
    s->offsetX -= open.x;
    s->offsetY -= open.y;
    // Nothing goes through outside of the mask, and inside as much as it is opaque, up to the restore.
    SkMatrix total = s->canvas->getTotalMatrix();
    s->canvas->resetMatrix();
    if (drawn) {
        s->canvas->clipShader(drawn->makeShader(SkTileMode::kDecal, SkTileMode::kDecal, SkSamplingOptions(),
                                                SkMatrix::Translate(open.x, open.y)));
    } else {
        s->canvas->clipRect(SkRect::MakeEmpty());
    }
    s->canvas->setMatrix(total);
}

extern "C" void skb_mask_begin(skb_ctx *s) {
    SkPaint p;
    p.setBlendMode(SkBlendMode::kDstIn);
    s->canvas->saveLayer(nullptr, &p);
}

/// Mixed in sRGB, as CoreGraphics mixes them, whatever the space of the surface.
static SkGradient::Interpolation interpolation() {
    SkGradient::Interpolation mixed;
    mixed.fColorSpace = SkGradient::Interpolation::ColorSpace::kSRGB;
    return mixed;
}

/// A gradient as Skia takes it, mixed in sRGB without premultiplying, as CoreGraphics does, and going on with its end
/// colors beyond them.
struct Gradient {
    std::vector<SkColor4f> colors;
    std::vector<float> locations;
    SkGradient make() const {
        return SkGradient(SkGradient::Colors(SkSpan<const SkColor4f>(colors), SkSpan<const float>(locations), SkTileMode::kClamp,
                                             SkColorSpace::MakeSRGB()),
                          interpolation());
    }
};

static Gradient gradient(const float *colors, const float *locations, int count) {
    Gradient made;
    for (int i = 0; i < count; i++) {
        made.colors.push_back(SkColor4f{colors[i * 4], colors[i * 4 + 1], colors[i * 4 + 2], colors[i * 4 + 3]});
        made.locations.push_back(locations[i]);
    }
    return made;
}

extern "C" void skb_shader_linear(skb_ctx *s, float x0, float y0, float x1, float y1, const float *colors,
                                  const float *locations, int count) {
    SkPoint points[2] = {{x0, y0}, {x1, y1}};
    s->shader = SkShaders::LinearGradient(points, gradient(colors, locations, count).make());
}

extern "C" void skb_shader_radial(skb_ctx *s, float cx, float cy, float r0, float r1, float heightScale, const float *colors,
                                  const float *locations, int count) {
    SkMatrix squeeze = SkMatrix::Translate(0, cy) * SkMatrix::Scale(1, heightScale) * SkMatrix::Translate(0, -cy);
    s->shader = SkShaders::TwoPointConicalGradient({cx, cy}, r0, {cx, cy}, r1, gradient(colors, locations, count).make(),
                                                   heightScale == 1 ? nullptr : &squeeze);
}

extern "C" void skb_shader_conic(skb_ctx *s, float cx, float cy, float angle, const float *colors, const float *locations,
                                 int count) {
    SkMatrix turn = SkMatrix::Translate(cx, cy) * SkMatrix::RotateRad(angle) * SkMatrix::Translate(-cx, -cy);
    s->shader = SkShaders::SweepGradient({cx, cy}, gradient(colors, locations, count).make(), &turn);
}

extern "C" void skb_shader_clear(skb_ctx *s) { s->shader.reset(); }

extern "C" void skb_save_layer_shadow(skb_ctx *s, float alpha, float x, float y, float w, float h, float dx, float dy,
                                      float sigma, float r, float g, float b, float a) {
    SkPaint p;
    p.setAlphaf(alpha);
    mix(p, s->mode);
    p.setImageFilter(SkImageFilters::DropShadow(dx, dy, sigma, sigma, SkColor4f{r, g, b, a}, SkColorSpace::MakeSRGB(), nullptr));
    SkRect bounds = SkRect::MakeXYWH(x, y, w, h);
    s->canvas->saveLayer(w > 0 && h > 0 ? &bounds : nullptr, &p);
}

extern "C" void skb_fill(skb_ctx *s, int evenOdd, float r, float g, float b, float a) {
    s->path.setFillType(evenOdd ? SkPathFillType::kEvenOdd : SkPathFillType::kWinding);
    s->canvas->drawPath(s->path.snapshot(), painting(s, r, g, b, a));
}

extern "C" void skb_stroke(skb_ctx *s, float width, int cap, int join, float miter, const float *dash, int dashCount,
                           float phase, float r, float g, float b, float a) {
    SkPaint p = painting(s, r, g, b, a);
    p.setStyle(SkPaint::kStroke_Style);
    p.setStrokeWidth(width);
    p.setStrokeCap(cap == 1 ? SkPaint::kRound_Cap : cap == 2 ? SkPaint::kSquare_Cap : SkPaint::kButt_Cap);
    p.setStrokeJoin(join == 1 ? SkPaint::kRound_Join : join == 2 ? SkPaint::kBevel_Join : SkPaint::kMiter_Join);
    p.setStrokeMiter(miter);
    if (dashCount >= 2) p.setPathEffect(SkDashPathEffect::Make(SkSpan<const SkScalar>(dash, dashCount & ~1), phase));
    s->canvas->drawPath(s->path.snapshot(), p);
}

extern "C" void skb_rect(skb_ctx *s, float x, float y, float w, float h, float r, float g, float b, float a) {
    s->canvas->drawRect(SkRect::MakeXYWH(x, y, w, h), painting(s, r, g, b, a));
}

extern "C" void skb_oval(skb_ctx *s, float x, float y, float w, float h, float r, float g, float b, float a) {
    s->canvas->drawOval(SkRect::MakeXYWH(x, y, w, h), paint(s, r, g, b, a));
}

extern "C" void skb_line(skb_ctx *s, float x0, float y0, float x1, float y1, float width, int cap, float r, float g, float b, float a) {
    SkPaint p = paint(s, r, g, b, a);
    p.setStyle(SkPaint::kStroke_Style);
    p.setStrokeWidth(width);
    p.setStrokeCap(cap == 1 ? SkPaint::kRound_Cap : cap == 2 ? SkPaint::kSquare_Cap : SkPaint::kButt_Cap);
    s->canvas->drawLine(x0, y0, x1, y1, p);
}

extern "C" void skb_clip(skb_ctx *s, int evenOdd, int antialias) {
    s->path.setFillType(evenOdd ? SkPathFillType::kEvenOdd : SkPathFillType::kWinding);
    s->canvas->clipPath(s->path.snapshot(), antialias != 0);
}

extern "C" void skb_clip_rect(skb_ctx *s, float x, float y, float w, float h, int antialias) {
    s->canvas->clipRect(SkRect::MakeXYWH(x, y, w, h), SkClipOp::kIntersect, antialias != 0);
}

/// The font CoreText sets a text in: the named one, or the system's at `weight`, at its size.
static CTFontRef makeFont(const char *name, int monospaced, float size, float weight, int italic) {
    if (name) {
        CFStringRef n = CFStringCreateWithCString(nullptr, name, kCFStringEncodingUTF8);
        CTFontRef font = CTFontCreateWithName(n, size, nullptr);
        CFRelease(n);
        if (!italic) return font;
        CTFontRef slanted = CTFontCreateCopyWithSymbolicTraits(font, size, nullptr, kCTFontItalicTrait, kCTFontItalicTrait);
        if (!slanted) return font;
        CFRelease(font);
        return slanted;
    }
    CTFontRef ui = CTFontCreateUIFontForLanguage(monospaced ? kCTFontUIFontUserFixedPitch : kCTFontUIFontSystem, size, nullptr);
    CFNumberRef w = CFNumberCreate(nullptr, kCFNumberFloatType, &weight);
    float slant = italic ? 0.07f : 0;
    CFNumberRef sl = CFNumberCreate(nullptr, kCFNumberFloatType, &slant);
    const void *traitKeys[] = {kCTFontWeightTrait, kCTFontSlantTrait};
    const void *traitValues[] = {w, sl};
    CFDictionaryRef traits = CFDictionaryCreate(nullptr, traitKeys, traitValues, italic ? 2 : 1, &kCFTypeDictionaryKeyCallBacks,
                                                &kCFTypeDictionaryValueCallBacks);
    const void *keys[] = {kCTFontTraitsAttribute};
    const void *values[] = {traits};
    CFDictionaryRef attributes = CFDictionaryCreate(nullptr, keys, values, 1, &kCFTypeDictionaryKeyCallBacks,
                                                    &kCFTypeDictionaryValueCallBacks);
    CTFontDescriptorRef descriptor = CTFontDescriptorCreateWithAttributes(attributes);
    CTFontRef font = CTFontCreateCopyWithAttributes(ui, size, nullptr, descriptor);
    CFRelease(descriptor); CFRelease(attributes); CFRelease(traits); CFRelease(sl); CFRelease(w); CFRelease(ui);
    return font;
}

/// The typeface of Skia for a font CoreText set a run in, kept by its name and size.
static sk_sp<SkTypeface> face(skb_ctx *s, CTFontRef font) {
    CFStringRef name = CTFontCopyPostScriptName(font);
    char buffer[256] = {0};
    CFStringGetCString(name, buffer, sizeof buffer, kCFStringEncodingUTF8);
    CFRelease(name);
    std::string key = std::string(buffer) + "|" + std::to_string(int(CTFontGetSize(font) * 100));
    auto found = s->faces.find(key);
    if (found != s->faces.end()) return found->second;
    sk_sp<SkTypeface> made = SkMakeTypefaceFromCTFont(font);
    s->faces[key] = made;
    return made;
}

/// The line CoreText sets, kept by its text and font; the kept lines are let go once there are too many.
static const SetLine &setLine(skb_ctx *s, const char *utf8, size_t length, const char *fontName, int monospaced, float size,
                              float weight, int italic) {
    std::string key = std::string(fontName ? fontName : "") + "|" + std::to_string(monospaced) + "|" +
        std::to_string(int(size * 100)) + "|" + std::to_string(int(weight * 1000)) + "|" + std::to_string(italic) + "|" +
        std::string(utf8, length);
    auto found = s->lines.find(key);
    if (found != s->lines.end()) return found->second;
    if (s->lines.size() > 4096) s->lines.clear();
    SetLine set;
    CTFontRef font = makeFont(fontName, monospaced, size, weight, italic);
    CFStringRef string = CFStringCreateWithBytes(nullptr, (const UInt8 *)utf8, length, kCFStringEncodingUTF8, false);
    if (string) {
        const void *keys[] = {kCTFontAttributeName};
        const void *values[] = {font};
        CFDictionaryRef attributes = CFDictionaryCreate(nullptr, keys, values, 1, &kCFTypeDictionaryKeyCallBacks,
                                                        &kCFTypeDictionaryValueCallBacks);
        CFAttributedStringRef text = CFAttributedStringCreate(nullptr, string, attributes);
        CTLineRef line = CTLineCreateWithAttributedString(text);
        CGFloat ascent = 0, descent = 0, leading = 0;
        set.width = (float)CTLineGetTypographicBounds(line, &ascent, &descent, &leading);
        set.ascent = (float)ascent;
        CFArrayRef runs = CTLineGetGlyphRuns(line);
        for (CFIndex r = 0; r < CFArrayGetCount(runs); r++) {
            CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, r);
            CFIndex count = CTRunGetGlyphCount(run);
            if (count == 0) continue;
            CTFontRef runFont = (CTFontRef)CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
            if (!runFont) runFont = font;
            SetLine::Run part;
            part.face = face(s, runFont);
            part.size = (float)CTFontGetSize(runFont);
            std::vector<CGGlyph> glyphs(count);
            std::vector<CGPoint> points(count);
            CTRunGetGlyphs(run, CFRangeMake(0, 0), glyphs.data());
            CTRunGetPositions(run, CFRangeMake(0, 0), points.data());
            part.glyphs.assign(glyphs.begin(), glyphs.end());
            for (const CGPoint &point : points) part.positions.push_back(SkPoint::Make((float)point.x, -(float)point.y));
            set.runs.push_back(std::move(part));
        }
        CFRelease(line); CFRelease(text); CFRelease(attributes); CFRelease(string);
    }
    CFRelease(font);
    return s->lines.emplace(key, std::move(set)).first->second;
}

extern "C" int skb_text(skb_ctx *s, const char *utf8, size_t length, const char *fontName, int monospaced, float size, float weight, int italic,
                         float x, float y, float w, float h, int align, float r, float g, float b, float a) {
    const SetLine &line = setLine(s, utf8, length, fontName, monospaced, size, weight, italic);
    // A line that does not fit is cut short by the text layout: the caller draws it so.
    if (line.width > w + 0.5f) return 0;
    float left = align == 1 ? x + (w - line.width) / 2 : align == 2 ? x + w - line.width : x;
    SkPaint p = paint(s, r, g, b, a);
    for (const SetLine::Run &run : line.runs) {
        SkFont font(run.face, run.size);
        font.setEdging(SkFont::Edging::kSubpixelAntiAlias);
        font.setSubpixel(true);
        font.setHinting(SkFontHinting::kNone);
        s->canvas->drawGlyphs(SkSpan<const SkGlyphID>(run.glyphs), SkSpan<const SkPoint>(run.positions),
                              SkPoint::Make(left, y + line.ascent), font, p);
    }
    return 1;
}

extern "C" int skb_font(skb_ctx *s, const void *ctFont) {
    CTFontRef font = (CTFontRef)ctFont;
    if (!font) return 0;
    CFStringRef name = CTFontCopyPostScriptName(font);
    char buffer[256] = {0};
    CFStringGetCString(name, buffer, sizeof buffer, kCFStringEncodingUTF8);
    CFRelease(name);
    std::string key = std::string(buffer) + "|" + std::to_string(int(CTFontGetSize(font) * 100));
    auto found = s->fontIDs.find(key);
    if (found != s->fontIDs.end()) return found->second;
    sk_sp<SkTypeface> typeface = face(s, font);
    if (!typeface) return 0;
    SkFont made(typeface, (float)CTFontGetSize(font));
    made.setEdging(SkFont::Edging::kSubpixelAntiAlias);
    made.setSubpixel(true);
    made.setHinting(SkFontHinting::kNone);
    s->fonts.push_back(made);
    int id = (int)s->fonts.size();
    s->fontIDs[key] = id;
    return id;
}

extern "C" void skb_glyphs(skb_ctx *s, int font, const uint16_t *glyphs, const double *positions, int count, float x, float y,
                           float r, float g, float b, float a) {
    if (font < 1 || font > (int)s->fonts.size() || count <= 0) return;
    static thread_local std::vector<SkPoint> points;
    points.resize(count);
    for (int i = 0; i < count; i++) points[i] = SkPoint::Make((float)positions[i * 2], (float)positions[i * 2 + 1]);
    s->canvas->drawGlyphs(SkSpan<const SkGlyphID>(glyphs, count), SkSpan<const SkPoint>(points.data(), count),
                          SkPoint::Make(x, y), s->fonts[font - 1], paint(s, r, g, b, a));
}

extern "C" void skb_finish(skb_ctx *s, int wait) {
    if (!s->surface) return;
    s->context->flushAndSubmit(s->surface.get(), wait ? GrSyncCpu::kYes : GrSyncCpu::kNo);
}

extern "C" int skb_read(skb_ctx *s, void *rgba, size_t rowBytes) {
    if (!s->surface) return 0;
    SkImageInfo info = SkImageInfo::Make(s->width, s->height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB());
    return s->surface->readPixels(info, rgba, rowBytes, 0, 0) ? 1 : 0;
}

extern "C" skb_ctx *skb_create_with(void *device, void *queue) {
    auto *s = new skb_ctx();
    s->device = (__bridge id<MTLDevice>)device;
    s->queue = (__bridge id<MTLCommandQueue>)queue;
    GrMtlBackendContext backend = {};
    backend.fDevice.retain((__bridge GrMTLHandle)s->device);
    backend.fQueue.retain((__bridge GrMTLHandle)s->queue);
    s->context = GrDirectContexts::MakeMetal(backend);
    if (!s->context) { delete s; return nullptr; }
    return s;
}

extern "C" int skb_begin_drawable(skb_ctx *s, void *metalLayer, double scale, float r, float g, float b, float a) {
    CAMetalLayer *layer = (__bridge CAMetalLayer *)metalLayer;
    id<CAMetalDrawable> drawable = [layer nextDrawable];
    if (!drawable) return 0;
    GrMtlTextureInfo info;
    info.fTexture.retain((__bridge GrMTLHandle)drawable.texture);
    int w = (int)drawable.texture.width, h = (int)drawable.texture.height;
    GrBackendRenderTarget target = GrBackendRenderTargets::MakeMtl(w, h, info);
    s->surface = SkSurfaces::WrapBackendRenderTarget(s->context.get(), target, kTopLeft_GrSurfaceOrigin, kBGRA_8888_SkColorType,
                                                     SkColorSpace::MakeSRGB(), &lcdProps);
    if (!s->surface) return 0;
    s->drawable = drawable;
    s->width = w; s->height = h;
    s->canvas = s->surface->getCanvas();
    s->canvas->clear(SkColor4f{r, g, b, a});
    s->canvas->scale(scale, scale);
    return 1;
}

extern "C" void skb_present(skb_ctx *s) {
    if (!s->surface) return;
    s->context->flushAndSubmit(s->surface.get(), GrSyncCpu::kNo);
    id<MTLCommandBuffer> buffer = [s->queue commandBuffer];
    [buffer presentDrawable:s->drawable];
    [buffer commit];
    s->surface.reset();
    s->canvas = nullptr;
    s->drawable = nil;
}

extern "C" int skb_image_make(skb_ctx *s, const void *rgba, int width, int height, size_t rowBytes, int space) {
    SkImageInfo info = SkImageInfo::Make(width, height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, colorSpace(space));
    sk_sp<SkImage> raster = SkImages::RasterFromPixmapCopy(SkPixmap(info, rgba, rowBytes));
    if (!raster) return 0;
    sk_sp<SkImage> texture = SkImages::TextureFromImage(s->context.get(), raster.get());
    int id = s->nextImage++;
    s->images[id] = texture ? texture : raster;
    return id;
}

extern "C" int skb_picture_make(skb_ctx *s, const void *rgba, int width, int height, size_t rowBytes, int space) {
    SkImageInfo info = SkImageInfo::Make(width, height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, colorSpace(space));
    sk_sp<SkImage> raster = SkImages::RasterFromPixmapCopy(SkPixmap(info, rgba, rowBytes));
    if (!raster) return 0;
    sk_sp<SkImage> texture = SkImages::TextureFromImage(s->context.get(), raster.get(), skgpu::Mipmapped::kYes);
    int id = s->nextImage++;
    s->images[id] = texture ? texture : raster;
    return id;
}

extern "C" void skb_image_draw(skb_ctx *s, int image, float x, float y, float width, float height, float alpha) {
    auto found = s->images.find(image);
    if (found == s->images.end()) return;
    s->canvas->save();
    s->canvas->resetMatrix();
    SkPaint p;
    p.setAlphaf(alpha);
    mix(p, s->mode);
    s->canvas->drawImageRect(found->second, SkRect::MakeXYWH(x - s->offsetX, y - s->offsetY, width, height), SkSamplingOptions(), &p);
    s->canvas->restore();
}

extern "C" void skb_image_draw_part(skb_ctx *s, int image, int sx, int sy, int sw, int sh, float x, float y, float w,
                                    float h, float alpha, int quality, int antialias, float tintR, float tintG, float tintB,
                                    float tintA, float tileW, float tileH) {
    auto found = s->images.find(image);
    if (found == s->images.end()) return;
    sk_sp<SkImage> picture = found->second;
    SkIRect part = sw > 0 ? SkIRect::MakeXYWH(sx, sy, sw, sh) : picture->bounds();
    if (!part.intersect(picture->bounds())) return;
    // Smoothed pictures that are drawn larger are smoothed as CoreGraphics does, nearly; smaller ones take the smaller
    // sizes kept.
    SkRect drawn = s->canvas->getTotalMatrix().mapRect(tileW > 0 ? SkRect::MakeWH(tileW, tileH) : SkRect::MakeWH(w, h));
    bool larger = drawn.width() >= part.width() && drawn.height() >= part.height();
    SkSamplingOptions sampling = quality == 0 ? SkSamplingOptions(SkFilterMode::kNearest)
        : larger ? SkSamplingOptions(SkCubicResampler::CatmullRom())
        : quality == 1 ? SkSamplingOptions(SkFilterMode::kLinear)
        : quality == 2 ? SkSamplingOptions(SkFilterMode::kLinear, SkMipmapMode::kNearest)
        : SkSamplingOptions(SkFilterMode::kLinear, SkMipmapMode::kLinear);
    SkPaint p;
    p.setAlphaf(alpha);
    p.setAntiAlias(antialias != 0);
    mix(p, s->mode);
    // A stencil: the picture picks where the color goes, and how much of it.
    if (tintA >= 0) p.setColorFilter(SkColorFilters::Blend(SkColor4f{tintR, tintG, tintB, tintA}, nullptr, SkBlendMode::kSrcIn));
    SkRect area = SkRect::MakeXYWH(x, y, w, h);
    if (tileW > 0 && tileH > 0) {
        sk_sp<SkImage> cut = part == picture->bounds() ? picture : SkImages::SubsetTextureFrom(s->context.get(), picture.get(), part);
        if (!cut) return;
        // The first tile at the upper left corner.
        SkMatrix tiles = SkMatrix::Translate(x, y);
        tiles.preScale(tileW / part.width(), tileH / part.height());
        // Tiles are smoothed as the picture is.
        p.setShader(cut->makeShader(SkTileMode::kRepeat, SkTileMode::kRepeat, sampling, tiles));
        s->canvas->drawRect(area, p);
        return;
    }
    SkMatrix total = s->canvas->getTotalMatrix();
    if (antialias == 0 && total.isScaleTranslate()) {
        // Without smoothed edges CoreGraphics covers all the pixels the rectangle touches, going on with the edges of the
        // picture.
        SkRect device = total.mapRect(area).makeInset(0.001f, 0.001f);
        SkMatrix inverse;
        if (total.invert(&inverse)) {
            sk_sp<SkImage> cut = part == picture->bounds() ? picture : SkImages::SubsetTextureFrom(s->context.get(), picture.get(), part);
            if (!cut) return;
            SkMatrix place = SkMatrix::RectToRect(SkRect::MakeWH(part.width(), part.height()), area);
            p.setShader(cut->makeShader(SkTileMode::kClamp, SkTileMode::kClamp, sampling, place));
            s->canvas->drawRect(inverse.mapRect(SkRect::Make(device.roundOut())), p);
            return;
        }
    }
    s->canvas->drawImageRect(picture, SkRect::Make(part), area, sampling, &p, SkCanvas::kStrict_SrcRectConstraint);
}

extern "C" void skb_image_draw_nine(skb_ctx *s, int image, int left, int top, int right, int bottom, float x, float y,
                                    float w, float h, float alpha, int quality, float tintR, float tintG, float tintB,
                                    float tintA) {
    auto found = s->images.find(image);
    if (found == s->images.end()) return;
    SkImage *picture = found->second.get();
    int xDivs[] = {left, picture->width() - right}, yDivs[] = {top, picture->height() - bottom};
    if (left <= 0 || top <= 0 || xDivs[1] <= left || yDivs[1] <= top) return;
    SkCanvas::Lattice lattice{xDivs, yDivs, nullptr, 2, 2, nullptr, nullptr};
    SkPaint p;
    p.setAlphaf(alpha);
    mix(p, s->mode);
    if (tintA >= 0) p.setColorFilter(SkColorFilters::Blend(SkColor4f{tintR, tintG, tintB, tintA}, nullptr, SkBlendMode::kSrcIn));
    s->canvas->drawImageLattice(picture, lattice, SkRect::MakeXYWH(x, y, w, h),
                                quality == 0 ? SkFilterMode::kNearest : SkFilterMode::kLinear, &p);
}

extern "C" void skb_image_free(skb_ctx *s, int image) { s->images.erase(image); }

extern "C" void skb_present_read(skb_ctx *s, void *bgra, size_t rowBytes) {
    if (!s->surface) return;
    s->context->flushAndSubmit(s->surface.get(), GrSyncCpu::kYes);
    id<MTLTexture> texture = s->drawable.texture;
    [texture getBytes:bgra bytesPerRow:rowBytes fromRegion:MTLRegionMake2D(0, 0, texture.width, texture.height) mipmapLevel:0];
    id<MTLCommandBuffer> buffer = [s->queue commandBuffer];
    [buffer presentDrawable:s->drawable];
    [buffer commit];
    s->surface.reset();
    s->canvas = nullptr;
    s->drawable = nil;
}

#else

extern "C" {
int skb_available(void) { return 0; }
skb_ctx *skb_create(int, int, int) { return nullptr; }
skb_ctx *skb_create_with(void *, void *) { return nullptr; }
void skb_destroy(skb_ctx *) {}
void skb_begin(skb_ctx *, double, float, float, float, float) {}
int skb_begin_drawable(skb_ctx *, void *, double, float, float, float, float) { return 0; }
void skb_finish(skb_ctx *, int) {}
void skb_present(skb_ctx *) {}
void skb_present_read(skb_ctx *, void *, size_t) {}
int skb_back_make(skb_ctx *, int, int, int) { return 0; }
void skb_back_free(skb_ctx *, int) {}
int skb_back_begin(skb_ctx *, int, double) { return 0; }
int skb_back_show(skb_ctx *, int, void *, void *, size_t) { return 0; }
int skb_back_scroll(skb_ctx *, int, int, int, int, int, int, int) { return 0; }
int skb_back_read(skb_ctx *, int, void *, size_t) { return 0; }
void skb_clear(skb_ctx *) {}
int skb_save_count(skb_ctx *) { return 0; }
void skb_restore_to(skb_ctx *, int) {}
int skb_read(skb_ctx *, void *, size_t) { return 0; }
void skb_save(skb_ctx *) {}
void skb_restore(skb_ctx *) {}
void skb_save_layer(skb_ctx *, float, float, float, float, float) {}
void skb_save_layer_shadow(skb_ctx *, float, float, float, float, float, float, float, float, float, float, float, float) {}
void skb_shader_linear(skb_ctx *, float, float, float, float, const float *, const float *, int) {}
void skb_shader_radial(skb_ctx *, float, float, float, float, float, const float *, const float *, int) {}
void skb_shader_conic(skb_ctx *, float, float, float, const float *, const float *, int) {}
void skb_shader_clear(skb_ctx *) {}
void skb_concat(skb_ctx *, double, double, double, double, double, double) {}
void skb_path_reset(skb_ctx *) {}
void skb_path_move(skb_ctx *, float, float) {}
void skb_path_line(skb_ctx *, float, float) {}
void skb_path_quad(skb_ctx *, float, float, float, float) {}
void skb_path_cubic(skb_ctx *, float, float, float, float, float, float) {}
void skb_path_close(skb_ctx *) {}
void skb_path_oval(skb_ctx *, float, float, float, float) {}
void skb_fill(skb_ctx *, int, float, float, float, float) {}
void skb_stroke(skb_ctx *, float, int, int, float, const float *, int, float, float, float, float, float) {}
void skb_rect(skb_ctx *, float, float, float, float, float, float, float, float) {}
void skb_oval(skb_ctx *, float, float, float, float, float, float, float, float) {}
void skb_line(skb_ctx *, float, float, float, float, float, int, float, float, float, float) {}
void skb_clip(skb_ctx *, int, int) {}
void skb_clip_rect(skb_ctx *, float, float, float, float, int) {}
int skb_text(skb_ctx *, const char *, size_t, const char *, int, float, float, int, float, float, float, float, int,
             float, float, float, float) { return 0; }
int skb_image_make(skb_ctx *, const void *, int, int, size_t, int) { return 0; }
void skb_image_draw(skb_ctx *, int, float, float, float, float, float) {}
void skb_image_draw_part(skb_ctx *, int, int, int, int, int, float, float, float, float, float, int, int, float, float, float,
                         float, float, float) {}
void skb_image_draw_nine(skb_ctx *, int, int, int, int, int, float, float, float, float, float, int, float, float, float, float) {}
void skb_paint_in(skb_ctx *, int) {}
void skb_blend(skb_ctx *, int) {}
void skb_save_layer_blend(skb_ctx *, float, int) {}
int skb_offscreen_begin(skb_ctx *, float, float, float, float, float, int) { return 0; }
void skb_offscreen_end_projected(skb_ctx *, const double *, double, double, double, double, double, float, int) {}
void skb_offscreen_end(skb_ctx *, float, const float *, float, int) {}
int skb_offscreen_end_keep(skb_ctx *, float, const float *, float, int, float *, float *, float *, float *) { return 0; }
void skb_offscreen_end_threshold(skb_ctx *, float, float, float, float, float, float, float, int) {}
int skb_offscreen_end_threshold_keep(skb_ctx *, float, float, float, float, float, float, float, int, float *, float *, float *, float *) { return 0; }
void skb_offscreen_end_shadow(skb_ctx *, float, float, float, float, float, float, float, int, int, float, int) {}
int skb_offscreen_end_shadow_keep(skb_ctx *, float, float, float, float, float, float, float, int, int, float, int, float *, float *, float *, float *) { return 0; }
const void *skb_offscreen_texture(skb_ctx *, int *, int *, int *, int *) { return nullptr; }
void skb_offscreen_end_mtl(skb_ctx *, const void *, int, int, float, float, float, float, float, int) {}
int skb_offscreen_end_mtl_keep(skb_ctx *, const void *, int, int, float, float, float, float, float, int, float *, float *, float *, float *) { return 0; }
int skb_path_device_bounds(skb_ctx *, float, int *, int *, int *, int *) { return 0; }
int skb_shader_mtl(skb_ctx *, const void *, int, int, int, int, int) { return 0; }
void skb_mask_begin(skb_ctx *) {}
void skb_clip_mask_end(skb_ctx *) {}
void skb_image_free(skb_ctx *, int) {}
int skb_picture_make(skb_ctx *, const void *, int, int, size_t, int) { return 0; }
int skb_font(skb_ctx *, const void *) { return 0; }
void skb_glyphs(skb_ctx *, int, const uint16_t *, const double *, int, float, float, float, float, float, float) {}
}

#endif
