// Drawing with Skia on the GPU of the Mac, through Metal. Built without Skia, every function does nothing.
#include "CSkia.h"

#if __has_include("include/core/SkCanvas.h")
#import <Metal/Metal.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/CAMetalLayer.h>
#include "include/core/SkCanvas.h"
#include "include/core/SkColorSpace.h"
#include "include/core/SkFont.h"
#include "include/core/SkFontMetrics.h"
#include "include/core/SkImage.h"
#include "include/core/SkPaint.h"
#include "include/core/SkPathBuilder.h"
#include "include/core/SkSurface.h"
#include "include/core/SkTypeface.h"
#include "include/effects/SkDashPathEffect.h"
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

struct skb_ctx {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    sk_sp<GrDirectContext> context;
    sk_sp<SkSurface> surface;
    SkCanvas *canvas = nullptr;
    SkPathBuilder path;
    std::map<std::string, sk_sp<SkTypeface>> faces;
    std::map<int, sk_sp<SkImage>> images;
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
    s->surface = SkSurfaces::RenderTarget(s->context.get(), skgpu::Budgeted::kNo, info, msaa, kTopLeft_GrSurfaceOrigin, nullptr);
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
extern "C" void skb_save(skb_ctx *s) { s->canvas->save(); }
extern "C" void skb_restore(skb_ctx *s) { if (s->canvas->getSaveCount() > 1) s->canvas->restore(); }
extern "C" void skb_save_layer(skb_ctx *s, float alpha) { s->canvas->saveLayerAlphaf(nullptr, alpha); }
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

static SkPaint paint(float r, float g, float b, float a) {
    SkPaint p(SkColor4f{r, g, b, a});
    p.setAntiAlias(true);
    return p;
}

extern "C" void skb_fill(skb_ctx *s, int evenOdd, float r, float g, float b, float a) {
    s->path.setFillType(evenOdd ? SkPathFillType::kEvenOdd : SkPathFillType::kWinding);
    s->canvas->drawPath(s->path.snapshot(), paint(r, g, b, a));
}

extern "C" void skb_stroke(skb_ctx *s, float width, int cap, int join, float miter, const float *dash, int dashCount,
                           float phase, float r, float g, float b, float a) {
    SkPaint p = paint(r, g, b, a);
    p.setStyle(SkPaint::kStroke_Style);
    p.setStrokeWidth(width);
    p.setStrokeCap(cap == 1 ? SkPaint::kRound_Cap : cap == 2 ? SkPaint::kSquare_Cap : SkPaint::kButt_Cap);
    p.setStrokeJoin(join == 1 ? SkPaint::kRound_Join : join == 2 ? SkPaint::kBevel_Join : SkPaint::kMiter_Join);
    p.setStrokeMiter(miter);
    if (dashCount >= 2) p.setPathEffect(SkDashPathEffect::Make(SkSpan<const SkScalar>(dash, dashCount & ~1), phase));
    s->canvas->drawPath(s->path.snapshot(), p);
}

extern "C" void skb_oval(skb_ctx *s, float x, float y, float w, float h, float r, float g, float b, float a) {
    s->canvas->drawOval(SkRect::MakeXYWH(x, y, w, h), paint(r, g, b, a));
}

extern "C" void skb_line(skb_ctx *s, float x0, float y0, float x1, float y1, float width, int cap, float r, float g, float b, float a) {
    SkPaint p = paint(r, g, b, a);
    p.setStyle(SkPaint::kStroke_Style);
    p.setStrokeWidth(width);
    p.setStrokeCap(cap == 1 ? SkPaint::kRound_Cap : cap == 2 ? SkPaint::kSquare_Cap : SkPaint::kButt_Cap);
    s->canvas->drawLine(x0, y0, x1, y1, p);
}

extern "C" void skb_clip(skb_ctx *s, int evenOdd, int antialias) {
    s->path.setFillType(evenOdd ? SkPathFillType::kEvenOdd : SkPathFillType::kWinding);
    s->canvas->clipPath(s->path.snapshot(), antialias != 0);
}

static sk_sp<SkTypeface> face(skb_ctx *s, const char *name, int monospaced, float weight, int italic) {
    std::string key = std::string(name ? name : "") + "|" + std::to_string(monospaced) + "|" + std::to_string(int(weight * 1000)) + "|" + std::to_string(italic);
    auto found = s->faces.find(key);
    if (found != s->faces.end()) return found->second;
    CTFontRef font = nullptr;
    if (name) {
        CFStringRef n = CFStringCreateWithCString(nullptr, name, kCFStringEncodingUTF8);
        font = CTFontCreateWithName(n, 12, nullptr);
        CFRelease(n);
    } else {
        CTFontRef ui = monospaced ? CTFontCreateUIFontForLanguage(kCTFontUIFontUserFixedPitch, 12, nullptr)
                                  : CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 12, nullptr);
        CFNumberRef w = CFNumberCreate(nullptr, kCFNumberFloatType, &weight);
        const void *traitKeys[] = {kCTFontWeightTrait};
        const void *traitValues[] = {w};
        CFDictionaryRef traits = CFDictionaryCreate(nullptr, traitKeys, traitValues, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        const void *keys[] = {kCTFontTraitsAttribute};
        const void *values[] = {traits};
        CFDictionaryRef attributes = CFDictionaryCreate(nullptr, keys, values, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CTFontDescriptorRef descriptor = CTFontDescriptorCreateWithAttributes(attributes);
        font = CTFontCreateCopyWithAttributes(ui, 12, nullptr, descriptor);
        CFRelease(descriptor); CFRelease(attributes); CFRelease(traits); CFRelease(w); CFRelease(ui);
    }
    sk_sp<SkTypeface> result = SkMakeTypefaceFromCTFont(font);
    CFRelease(font);
    s->faces[key] = result;
    return result;
}

extern "C" int skb_text(skb_ctx *s, const char *utf8, size_t length, const char *fontName, int monospaced, float size, float weight, int italic,
                         float x, float y, float w, float h, int align, float r, float g, float b, float a) {
    SkFont font(face(s, fontName, monospaced, weight, italic), size);
    font.setEdging(SkFont::Edging::kAntiAlias);
    font.setSubpixel(true);
    SkFontMetrics metrics;
    font.getMetrics(&metrics);
    float width = font.measureText(utf8, length, SkTextEncoding::kUTF8);
    // A line that does not fit is cut short by the text layout: the caller draws it so.
    if (width > w + 0.5f) return 0;
    float left = align == 1 ? x + (w - width) / 2 : align == 2 ? x + w - width : x;
    float baseline = y - metrics.fAscent;
    s->canvas->drawSimpleText(utf8, length, SkTextEncoding::kUTF8, left, baseline, font, paint(r, g, b, a));
    return 1;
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
                                                     SkColorSpace::MakeSRGB(), nullptr);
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

extern "C" int skb_image_make(skb_ctx *s, const void *rgba, int width, int height, size_t rowBytes) {
    SkImageInfo info = SkImageInfo::Make(width, height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB());
    sk_sp<SkImage> raster = SkImages::RasterFromPixmapCopy(SkPixmap(info, rgba, rowBytes));
    if (!raster) return 0;
    sk_sp<SkImage> texture = SkImages::TextureFromImage(s->context.get(), raster.get());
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
    s->canvas->drawImageRect(found->second, SkRect::MakeXYWH(x, y, width, height), SkSamplingOptions(), &p);
    s->canvas->restore();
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
int skb_read(skb_ctx *, void *, size_t) { return 0; }
void skb_save(skb_ctx *) {}
void skb_restore(skb_ctx *) {}
void skb_save_layer(skb_ctx *, float) {}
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
void skb_oval(skb_ctx *, float, float, float, float, float, float, float, float) {}
void skb_line(skb_ctx *, float, float, float, float, float, int, float, float, float, float) {}
void skb_clip(skb_ctx *, int, int) {}
int skb_text(skb_ctx *, const char *, size_t, const char *, int, float, float, int, float, float, float, float, int,
             float, float, float, float) { return 0; }
int skb_image_make(skb_ctx *, const void *, int, int, size_t) { return 0; }
void skb_image_draw(skb_ctx *, int, float, float, float, float, float) {}
void skb_image_free(skb_ctx *, int) {}
}

#endif
