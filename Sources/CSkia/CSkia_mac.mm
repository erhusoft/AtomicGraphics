// macOS Metal + CoreText backend for CSkia. Portable Ganesh/SkCanvas operations live in CSkia_common.cpp.
#include "CSkiaInternal.h"

#if defined(__APPLE__) && __has_include("include/core/SkCanvas.h")
#import <Metal/Metal.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/CAMetalLayer.h>
#include "include/gpu/ganesh/GrBackendSurface.h"
#include "include/gpu/ganesh/mtl/GrMtlBackendContext.h"
#include "include/gpu/ganesh/mtl/GrMtlBackendSurface.h"
#include "include/gpu/ganesh/mtl/GrMtlDirectContext.h"
#include "include/gpu/ganesh/mtl/GrMtlTypes.h"
#include "include/ports/SkTypeface_mac.h"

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

struct skb_platform {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<CAMetalDrawable> drawable;
    std::map<std::string, sk_sp<SkTypeface>> faces;
    std::map<std::string, SetLine> lines;
};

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
        kRGBA_8888_SkColorType, kPremul_SkAlphaType, skb_color_space(space),
        release, retained);
    if (!image) CFRelease(retained);
    return image;
}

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

static sk_sp<SkTypeface> face(skb_ctx *s, CTFontRef font) {
    CFStringRef name = CTFontCopyPostScriptName(font);
    char buffer[256] = {0};
    CFStringGetCString(name, buffer, sizeof buffer, kCFStringEncodingUTF8);
    CFRelease(name);
    std::string key = std::string(buffer) + "|" + std::to_string(int(CTFontGetSize(font) * 100));
    auto found = s->platform->faces.find(key);
    if (found != s->platform->faces.end()) return found->second;
    sk_sp<SkTypeface> made = SkMakeTypefaceFromCTFont(font);
    s->platform->faces[key] = made;
    return made;
}

static const SetLine &setLine(skb_ctx *s, const char *utf8, size_t length, const char *fontName, int monospaced, float size,
                              float weight, int italic) {
    std::string key = std::string(fontName ? fontName : "") + "|" + std::to_string(monospaced) + "|" +
        std::to_string(int(size * 100)) + "|" + std::to_string(int(weight * 1000)) + "|" + std::to_string(italic) + "|" +
        std::string(utf8, length);
    auto found = s->platform->lines.find(key);
    if (found != s->platform->lines.end()) return found->second;
    if (s->platform->lines.size() > 4096) s->platform->lines.clear();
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
    return s->platform->lines.emplace(key, std::move(set)).first->second;
}

extern "C" {

skb_ctx *skb_create(int width, int height, int msaa) {
    auto *s = new skb_ctx();
    s->platform = new skb_platform();
    s->width = width; s->height = height;
    s->platform->device = MTLCreateSystemDefaultDevice();
    s->platform->queue = [s->platform->device newCommandQueue];
    GrMtlBackendContext backend = {};
    backend.fDevice.retain((__bridge GrMTLHandle)s->platform->device);
    backend.fQueue.retain((__bridge GrMTLHandle)s->platform->queue);
    s->context = GrDirectContexts::MakeMetal(backend);
    if (!s->context) { delete s->platform; delete s; return nullptr; }
    SkImageInfo info = SkImageInfo::Make(width, height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB());
    s->surface = SkSurfaces::RenderTarget(s->context.get(), skgpu::Budgeted::kNo, info, msaa, kTopLeft_GrSurfaceOrigin, &skb_surface_props());
    if (!s->surface) { skb_destroy(s); return nullptr; }
    s->canvas = s->surface->getCanvas();
    return s;
}

skb_ctx *skb_create_with(void *device, void *queue) {
    auto *s = new skb_ctx();
    s->platform = new skb_platform();
    s->platform->device = (__bridge id<MTLDevice>)device;
    s->platform->queue = (__bridge id<MTLCommandQueue>)queue;
    GrMtlBackendContext backend = {};
    backend.fDevice.retain((__bridge GrMTLHandle)s->platform->device);
    backend.fQueue.retain((__bridge GrMTLHandle)s->platform->queue);
    s->context = GrDirectContexts::MakeMetal(backend);
    if (!s->context) { delete s->platform; delete s; return nullptr; }
    return s;
}

void skb_destroy(skb_ctx *s) {
    if (!s) return;
    skb_release_common(s, false);
    delete s->platform;
    delete s;
}

int skb_begin_drawable(skb_ctx *s, void *metalLayer, double scale, float r, float g, float b, float a) {
    CAMetalLayer *layer = (__bridge CAMetalLayer *)metalLayer;
    id<CAMetalDrawable> drawable = [layer nextDrawable];
    if (!drawable) return 0;
    GrMtlTextureInfo info;
    info.fTexture.retain((__bridge GrMTLHandle)drawable.texture);
    int w = (int)drawable.texture.width, h = (int)drawable.texture.height;
    GrBackendRenderTarget target = GrBackendRenderTargets::MakeMtl(w, h, info);
    s->surface = SkSurfaces::WrapBackendRenderTarget(s->context.get(), target, kTopLeft_GrSurfaceOrigin, kBGRA_8888_SkColorType,
                                                     SkColorSpace::MakeSRGB(), &skb_surface_props());
    if (!s->surface) return 0;
    s->platform->drawable = drawable;
    s->width = w; s->height = h;
    s->canvas = s->surface->getCanvas();
    s->canvas->clear(SkColor4f{r, g, b, a});
    s->canvas->scale(scale, scale);
    return 1;
}

void skb_present(skb_ctx *s) {
    if (!s->surface) return;
    s->context->flushAndSubmit(s->surface.get(), GrSyncCpu::kNo);
    id<MTLCommandBuffer> buffer = [s->platform->queue commandBuffer];
    [buffer presentDrawable:s->platform->drawable];
    [buffer commit];
    s->surface.reset();
    s->canvas = nullptr;
    s->platform->drawable = nil;
}

void skb_present_read(skb_ctx *s, void *bgra, size_t rowBytes) {
    if (!s->surface) return;
    s->context->flushAndSubmit(s->surface.get(), GrSyncCpu::kYes);
    id<MTLTexture> texture = s->platform->drawable.texture;
    [texture getBytes:bgra bytesPerRow:rowBytes fromRegion:MTLRegionMake2D(0, 0, texture.width, texture.height) mipmapLevel:0];
    id<MTLCommandBuffer> buffer = [s->platform->queue commandBuffer];
    [buffer presentDrawable:s->platform->drawable];
    [buffer commit];
    s->surface.reset();
    s->canvas = nullptr;
    s->platform->drawable = nil;
}

int skb_back_show(skb_ctx *s, int back, void *metalLayer, void *bgra, size_t rowBytes) {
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
                                                                 &skb_surface_props());
    if (!shown) return 0;
    SkPaint copy;
    copy.setBlendMode(SkBlendMode::kSrc);
    found->second->draw(shown->getCanvas(), 0, 0, SkSamplingOptions(), &copy);
    s->context->flushAndSubmit(shown.get(), bgra ? GrSyncCpu::kYes : GrSyncCpu::kNo);
    if (bgra) {
        id<MTLTexture> texture = drawable.texture;
        [texture getBytes:bgra bytesPerRow:rowBytes fromRegion:MTLRegionMake2D(0, 0, texture.width, texture.height) mipmapLevel:0];
    }
    id<MTLCommandBuffer> buffer = [s->platform->queue commandBuffer];
    [buffer presentDrawable:drawable];
    [buffer commit];
    return 1;
}

const void *skb_offscreen_texture(skb_ctx *s, int *outX, int *outY, int *outW, int *outH) {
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

int skb_offscreen_end_mtl_keep(skb_ctx *s, const void *mtlTexture, int space, int keepFallback,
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
    skb_mix(p, skb_blend_mode(mode));
    s->canvas->save();
    if (mtlTexture && clipW > 0 && clipH > 0) {
        s->canvas->clipRect(SkRect::MakeXYWH(clipX, clipY, clipW, clipH), true);
    }
    s->canvas->resetMatrix();
    s->canvas->drawImage(image, open.x, open.y, SkSamplingOptions(), &p);
    s->canvas->restore();
    if (!open.clipped && mtlTexture && (outX || outY)) {
        if (clipW <= 0 || clipH <= 0) {
            return skb_keep_image(s, image, open.x, open.y, outX, outY, outW, outH);
        }
        SkRect clippedDevice = s->canvas->getTotalMatrix().mapRect(SkRect::MakeXYWH(clipX, clipY, clipW, clipH));
        SkRect texDevice = SkRect::MakeXYWH(open.x, open.y, image->width(), image->height());
        if (clippedDevice.contains(texDevice)) {
            return skb_keep_image(s, image, open.x, open.y, outX, outY, outW, outH);
        }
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
                return skb_keep_image(s, kept, open.x, open.y, outX, outY, outW, outH);
            }
        }
    }
    return 0;
}

void skb_offscreen_end_mtl(skb_ctx *s, const void *mtlTexture, int space, int keepFallback,
                           float clipX, float clipY, float clipW, float clipH, float alpha, int mode) {
    skb_offscreen_end_mtl_keep(s, mtlTexture, space, keepFallback, clipX, clipY, clipW, clipH, alpha, mode,
                               nullptr, nullptr, nullptr, nullptr);
}

int skb_shader_mtl(skb_ctx *s, const void *mtlTexture, int x, int y, int width, int height, int space) {
    sk_sp<SkImage> image = borrowMtlTexture(s, mtlTexture, width, height, space);
    if (!image) return 0;
    SkMatrix inverse;
    if (!s->canvas->getTotalMatrix().invert(&inverse)) return 0;
    SkMatrix local = SkMatrix::Concat(inverse, SkMatrix::Translate((float)(x - s->offsetX), (float)(y - s->offsetY)));
    s->shader = image->makeShader(SkTileMode::kClamp, SkTileMode::kClamp, SkSamplingOptions(SkFilterMode::kNearest), local);
    return s->shader ? 1 : 0;
}

int skb_text(skb_ctx *s, const char *utf8, size_t length, const char *fontName, int monospaced, float size, float weight, int italic,
             float x, float y, float w, float h, int align, float r, float g, float b, float a) {
    (void)h;
    const SetLine &line = setLine(s, utf8, length, fontName, monospaced, size, weight, italic);
    if (line.width > w + 0.5f) return 0;
    float left = align == 1 ? x + (w - line.width) / 2 : align == 2 ? x + w - line.width : x;
    SkPaint p = skb_paint(s, r, g, b, a);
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

int skb_font(skb_ctx *s, const void *ctFont) {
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

int skb_draw_dwrite_layout(skb_ctx *, void *, float, float, float, float, float, float, const skb_text_color_run *, int) { return 0; }

} // extern "C"

#endif
