// Platform-independent Ganesh + SkCanvas implementation shared by macOS (Metal) and Windows (Direct3D 12).
// Built without Skia, this file provides all empty C stubs declared in CSkia.h so neither platform file duplicates them.
#include "CSkiaInternal.h"

#if __has_include("include/core/SkCanvas.h") && (defined(__APPLE__) || defined(SK_DIRECT3D))

#include "include/effects/SkDashPathEffect.h"
#include "include/effects/SkGradient.h"
#include "include/effects/SkImageFilters.h"
#include "include/effects/SkRuntimeEffect.h"
#include <cmath>

const SkSurfaceProps &skb_surface_props() {
#if defined(__APPLE__)
    // Letters smoothed as CoreGraphics smooths them on macOS: Skia asks CoreText for them so when the pixels have an order.
    static const SkSurfaceProps props(0, kRGB_H_SkPixelGeometry);
#else
    // Match Direct2D's D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE (Windows DirectWrite defaults: contrast 1.0, gamma 1.8).
    static const SkSurfaceProps props(0, kUnknown_SkPixelGeometry, 1.0f, 1.8f);
#endif
    return props;
}

sk_sp<SkColorSpace> skb_color_space(int space) {
    static sk_sp<SkColorSpace> p3 = SkColorSpace::MakeRGB(SkNamedTransferFn::kSRGB, SkNamedGamut::kDisplayP3);
    return space == 1 ? p3 : SkColorSpace::MakeSRGB();
}

/// CoreGraphics color burn / color dodge: the blended component is not clamped before alpha compositing,
/// so translucent colors burn darker and dodge lighter.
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

/// Plus darker (code 100), matching CoreGraphics.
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

static const int plusDarker = 100;

int skb_blend_mode(int mode) {
    return (mode >= 0 && mode <= (int)SkBlendMode::kLastMode) || mode == plusDarker ? mode : (int)SkBlendMode::kSrcOver;
}

void skb_mix(SkPaint &p, int mode) {
    if (mode == (int)SkBlendMode::kColorBurn && burn()) p.setBlender(burn());
    else if (mode == (int)SkBlendMode::kColorDodge && dodge()) p.setBlender(dodge());
    else if (mode == plusDarker && darker()) p.setBlender(darker());
    else p.setBlendMode((SkBlendMode)skb_blend_mode(mode == plusDarker ? 3 : mode));
}

SkPaint skb_paint(skb_ctx *s, float r, float g, float b, float a) {
    SkPaint p(SkColor4f{r, g, b, a});
    p.setAntiAlias(true);
    skb_mix(p, s->mode);
    return p;
}

static SkPaint painting(skb_ctx *s, float r, float g, float b, float a) {
    SkPaint p = skb_paint(s, r, g, b, a);
    if (s->shader) {
        p.setColor4f(SkColor4f{0, 0, 0, a});
        p.setShader(s->shader);
    }
    return p;
}

int skb_keep_image(skb_ctx *s, sk_sp<SkImage> image, int x, int y, float *outX, float *outY, float *outW, float *outH) {
    if (!image) return 0;
    int id = s->nextImage++;
    s->images[id] = image;
    if (outX) *outX = (float)(x + s->offsetX);
    if (outY) *outY = (float)(y + s->offsetY);
    if (outW) *outW = (float)image->width();
    if (outH) *outH = (float)image->height();
    return id;
}

void skb_release_common(skb_ctx *s, bool abandonContext) {
    if (!s) return;
    s->canvas = nullptr;
    s->offscreens.clear();
    s->images.clear();
    s->backs.clear();
    s->shader.reset();
    s->fonts.clear();
    s->fontIDs.clear();
    s->surface.reset();
    if (s->context) {
        if (abandonContext) {
            s->context->flushAndSubmit(GrSyncCpu::kYes);
            s->context->releaseResourcesAndAbandonContext();
        }
        s->context.reset();
    }
}

static void drawResult(skb_ctx *s, sk_sp<SkImage> image, int x, int y, float alpha, int mode) {
    SkPaint p;
    p.setAlphaf(alpha);
    skb_mix(p, skb_blend_mode(mode));
    s->canvas->save();
    s->canvas->resetMatrix();
    s->canvas->drawImage(image, x, y, SkSamplingOptions(), &p);
    s->canvas->restore();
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

static SkGradient::Interpolation interpolation() {
    SkGradient::Interpolation mixed;
    mixed.fColorSpace = SkGradient::Interpolation::ColorSpace::kSRGB;
    return mixed;
}

struct Gradient {
    std::vector<SkColor4f> colors;
    std::vector<float> locations;
    SkGradient make() const {
        return SkGradient(SkGradient::Colors(SkSpan<const SkColor4f>(colors), SkSpan<const float>(locations), SkTileMode::kClamp,
                                             SkColorSpace::MakeSRGB()),
                          interpolation());
    }
};

static Gradient makeGradient(const float *colors, const float *locations, int count) {
    Gradient made;
    for (int i = 0; i < count; i++) {
        made.colors.push_back(SkColor4f{colors[i * 4], colors[i * 4 + 1], colors[i * 4 + 2], colors[i * 4 + 3]});
        made.locations.push_back(locations[i]);
    }
    return made;
}

extern "C" {

int skb_available(void) { return 1; }

void skb_begin(skb_ctx *s, double scale, float r, float g, float b, float a) {
    if (!s || !s->surface) return;
    s->canvas = s->surface->getCanvas();
    s->canvas->restoreToCount(1);
    s->canvas->resetMatrix();
    s->canvas->clear(SkColor4f{r, g, b, a});
    s->canvas->scale((SkScalar)scale, (SkScalar)scale);
    s->mode = (int)SkBlendMode::kSrcOver;
}

void skb_finish(skb_ctx *s, int wait) {
    if (!s || !s->surface) return;
    s->context->flushAndSubmit(s->surface.get(), wait ? GrSyncCpu::kYes : GrSyncCpu::kNo);
}

int skb_read(skb_ctx *s, void *rgba, size_t rowBytes) {
    if (!s || !s->surface || !rgba) return 0;
    SkImageInfo info = SkImageInfo::Make(s->width, s->height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB());
    return s->surface->readPixels(info, rgba, rowBytes, 0, 0) ? 1 : 0;
}

int skb_back_make(skb_ctx *s, int width, int height, int space) {
    if (!s || !s->context || width <= 0 || height <= 0) return 0;
    SkImageInfo info = SkImageInfo::Make(width, height, kBGRA_8888_SkColorType, kPremul_SkAlphaType, skb_color_space(space));
    sk_sp<SkSurface> made = SkSurfaces::RenderTarget(s->context.get(), skgpu::Budgeted::kYes, info, 1,
                                                     kTopLeft_GrSurfaceOrigin, &skb_surface_props());
    if (!made) return 0;
    made->getCanvas()->clear(SK_ColorTRANSPARENT);
    int id = s->nextBack++;
    s->backs[id] = made;
    return id;
}

void skb_back_free(skb_ctx *s, int back) {
    if (s) s->backs.erase(back);
}

int skb_back_scroll(skb_ctx *s, int back, int x, int y, int w, int h, int dx, int dy) {
    if (!s || w <= 0 || h <= 0 || (dx == 0 && dy == 0)) return 0;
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

int skb_back_begin(skb_ctx *s, int back, double scale) {
    if (!s) return 0;
    auto found = s->backs.find(back);
    if (found == s->backs.end()) return 0;
    s->surface = found->second;
    s->canvas = s->surface->getCanvas();
    s->canvas->restoreToCount(1);
    s->canvas->resetMatrix();
    s->canvas->scale((SkScalar)scale, (SkScalar)scale);
    return 1;
}

int skb_back_read(skb_ctx *s, int back, void *rgba, size_t rowBytes) {
    if (!s || !rgba) return 0;
    auto found = s->backs.find(back);
    if (found == s->backs.end()) return 0;
    SkSurface *surface = found->second.get();
    s->context->flushAndSubmit(surface, GrSyncCpu::kYes);
    SkImageInfo info = SkImageInfo::Make(surface->width(), surface->height(), kRGBA_8888_SkColorType, kPremul_SkAlphaType,
                                         surface->imageInfo().refColorSpace());
    return surface->readPixels(info, rgba, rowBytes, 0, 0) ? 1 : 0;
}

void skb_clear(skb_ctx *s) { s->canvas->clear(SK_ColorTRANSPARENT); }
int skb_save_count(skb_ctx *s) { return s->canvas->getSaveCount(); }
void skb_restore_to(skb_ctx *s, int count) { s->canvas->restoreToCount(count); }
void skb_save(skb_ctx *s) { s->canvas->save(); }
void skb_restore(skb_ctx *s) { if (s->canvas->getSaveCount() > 1) s->canvas->restore(); }

void skb_save_layer(skb_ctx *s, float alpha, float x, float y, float w, float h) {
    SkRect bounds = SkRect::MakeXYWH(x, y, w, h);
    SkPaint p;
    p.setAlphaf(alpha);
    skb_mix(p, s->mode);
    s->canvas->saveLayer(w > 0 && h > 0 ? &bounds : nullptr, &p);
}

void skb_save_layer_shadow(skb_ctx *s, float alpha, float x, float y, float w, float h, float dx, float dy,
                           float sigma, float r, float g, float b, float a) {
    SkPaint p;
    p.setAlphaf(alpha);
    skb_mix(p, s->mode);
    p.setImageFilter(SkImageFilters::DropShadow(dx, dy, sigma, sigma, SkColor4f{r, g, b, a}, SkColorSpace::MakeSRGB(), nullptr));
    SkRect bounds = SkRect::MakeXYWH(x, y, w, h);
    s->canvas->saveLayer(w > 0 && h > 0 ? &bounds : nullptr, &p);
}

void skb_save_layer_blend(skb_ctx *s, float alpha, int mode) {
    SkPaint p;
    p.setAlphaf(alpha);
    skb_mix(p, skb_blend_mode(mode));
    s->canvas->saveLayer(nullptr, &p);
}

void skb_concat(skb_ctx *s, double a, double b, double c, double d, double tx, double ty) {
    s->canvas->concat(SkMatrix::MakeAll((SkScalar)a, (SkScalar)c, (SkScalar)tx,
                                        (SkScalar)b, (SkScalar)d, (SkScalar)ty, 0, 0, 1));
}

void skb_path_reset(skb_ctx *s) { s->path.reset(); }
void skb_path_move(skb_ctx *s, float x, float y) { s->path.moveTo(x, y); }
void skb_path_line(skb_ctx *s, float x, float y) { s->path.lineTo(x, y); }
void skb_path_quad(skb_ctx *s, float cx, float cy, float x, float y) { s->path.quadTo(cx, cy, x, y); }
void skb_path_cubic(skb_ctx *s, float a, float b, float c, float d, float x, float y) { s->path.cubicTo(a, b, c, d, x, y); }
void skb_path_close(skb_ctx *s) { s->path.close(); }
void skb_path_oval(skb_ctx *s, float x, float y, float w, float h) { s->path.addOval(SkRect::MakeXYWH(x, y, w, h)); }

int skb_path_device_bounds(skb_ctx *s, float outset, int *outX, int *outY, int *outW, int *outH) {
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

void skb_paint_in(skb_ctx *s, int isIn) { s->mode = int(isIn ? SkBlendMode::kSrcIn : SkBlendMode::kSrcOver); }
void skb_blend(skb_ctx *s, int mode) { s->mode = skb_blend_mode(mode); }

void skb_shader_linear(skb_ctx *s, float x0, float y0, float x1, float y1, const float *colors,
                       const float *locations, int count) {
    SkPoint points[2] = {{x0, y0}, {x1, y1}};
    s->shader = SkShaders::LinearGradient(points, makeGradient(colors, locations, count).make());
}

void skb_shader_radial(skb_ctx *s, float cx, float cy, float r0, float r1, float heightScale, const float *colors,
                       const float *locations, int count) {
    SkMatrix squeeze = SkMatrix::Translate(0, cy) * SkMatrix::Scale(1, heightScale) * SkMatrix::Translate(0, -cy);
    s->shader = SkShaders::TwoPointConicalGradient({cx, cy}, r0, {cx, cy}, r1, makeGradient(colors, locations, count).make(),
                                                   heightScale == 1 ? nullptr : &squeeze);
}

void skb_shader_conic(skb_ctx *s, float cx, float cy, float angle, const float *colors, const float *locations, int count) {
    SkMatrix turn = SkMatrix::Translate(cx, cy) * SkMatrix::RotateRad(angle) * SkMatrix::Translate(-cx, -cy);
    s->shader = SkShaders::SweepGradient({cx, cy}, makeGradient(colors, locations, count).make(), &turn);
}

void skb_shader_clear(skb_ctx *s) { s->shader.reset(); }

int skb_offscreen_begin(skb_ctx *s, float x, float y, float w, float h, float spread, int clips) {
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
    if (pixels.isEmpty() || pixels.width() > 16384 || pixels.height() > 16384) {
        pixels = SkIRect::MakeXYWH(-1, -1, 1, 1);
        clipped = true;
    }
    sk_sp<SkSurface> made = s->canvas->makeSurface(s->canvas->imageInfo().makeWH(pixels.width(), pixels.height()), &skb_surface_props());
    if (!made) return 0;
    made->getCanvas()->clear(SK_ColorTRANSPARENT);
    SkMatrix placed = SkMatrix::Translate((SkScalar)-pixels.x(), (SkScalar)-pixels.y());
    placed.preConcat(total);
    made->getCanvas()->setMatrix(placed);
    s->offscreens.push_back({made, s->canvas, pixels.x(), pixels.y(), clipped});
    s->canvas = made->getCanvas();
    s->offsetX += pixels.x();
    s->offsetY += pixels.y();
    return 1;
}

int skb_offscreen_end_keep(skb_ctx *s, float sigma, const float *matrix, float alpha, int mode,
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
        skb_mix(p, skb_blend_mode(mode));
        SkRect area = SkRect::MakeXYWH((SkScalar)open.x, (SkScalar)open.y, (SkScalar)drawn->width(), (SkScalar)drawn->height());
        if (sigma > 0) p.setImageFilter(SkImageFilters::Blur(sigma, sigma, SkTileMode::kDecal, nullptr, area));
        if (matrix) p.setColorFilter(SkColorFilters::Matrix(matrix));
        s->canvas->save();
        s->canvas->resetMatrix();
        s->canvas->drawImage(drawn, (SkScalar)open.x, (SkScalar)open.y, SkSamplingOptions(), &p);
        s->canvas->restore();
        return 0;
    }
    sk_sp<SkImage> result = drawn;
    if (sigma > 0 || matrix) {
        sk_sp<SkSurface> filtered = open.surface->makeSurface(open.surface->imageInfo());
        if (!filtered) {
            SkPaint p;
            p.setAlphaf(alpha);
            skb_mix(p, skb_blend_mode(mode));
            SkRect area = SkRect::MakeXYWH((SkScalar)open.x, (SkScalar)open.y, (SkScalar)drawn->width(), (SkScalar)drawn->height());
            if (sigma > 0) p.setImageFilter(SkImageFilters::Blur(sigma, sigma, SkTileMode::kDecal, nullptr, area));
            if (matrix) p.setColorFilter(SkColorFilters::Matrix(matrix));
            s->canvas->save();
            s->canvas->resetMatrix();
            s->canvas->drawImage(drawn, (SkScalar)open.x, (SkScalar)open.y, SkSamplingOptions(), &p);
            s->canvas->restore();
            return 0;
        }
        filtered->getCanvas()->clear(SK_ColorTRANSPARENT);
        SkPaint fp;
        SkRect area = SkRect::MakeWH((SkScalar)drawn->width(), (SkScalar)drawn->height());
        if (sigma > 0) fp.setImageFilter(SkImageFilters::Blur(sigma, sigma, SkTileMode::kDecal, nullptr, area));
        if (matrix) fp.setColorFilter(SkColorFilters::Matrix(matrix));
        filtered->getCanvas()->drawImage(drawn, 0, 0, SkSamplingOptions(), &fp);
        result = filtered->makeImageSnapshot();
    }
    if (!result) return 0;
    drawResult(s, result, open.x, open.y, alpha, mode);
    return skb_keep_image(s, result, open.x, open.y, outX, outY, outW, outH);
}

void skb_offscreen_end(skb_ctx *s, float sigma, const float *matrix, float alpha, int mode) {
    skb_offscreen_end_keep(s, sigma, matrix, alpha, mode, nullptr, nullptr, nullptr, nullptr);
}

int skb_offscreen_end_threshold_keep(skb_ctx *s, float low, float high, float r, float g, float b, float a,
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
            filtered->getCanvas()->drawRect(SkRect::MakeWH((SkScalar)drawn->width(), (SkScalar)drawn->height()), fp);
            if (sk_sp<SkImage> result = filtered->makeImageSnapshot()) {
                drawResult(s, result, open.x, open.y, alpha, mode);
                return skb_keep_image(s, result, open.x, open.y, outX, outY, outW, outH);
            }
        }
    }
    SkPaint p;
    p.setAlphaf(alpha);
    skb_mix(p, skb_blend_mode(mode));
    p.setShader(shader);
    p.setColorFilter(tint);
    s->canvas->save();
    s->canvas->resetMatrix();
    s->canvas->translate((SkScalar)open.x, (SkScalar)open.y);
    s->canvas->drawRect(SkRect::MakeWH((SkScalar)drawn->width(), (SkScalar)drawn->height()), p);
    s->canvas->restore();
    return 0;
}

void skb_offscreen_end_threshold(skb_ctx *s, float low, float high, float r, float g, float b, float a, float alpha, int mode) {
    skb_offscreen_end_threshold_keep(s, low, high, r, g, b, a, alpha, mode, nullptr, nullptr, nullptr, nullptr);
}

int skb_offscreen_end_shadow_keep(skb_ctx *s, float dx, float dy, float sigma, float r, float g, float b, float a,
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
    SkRect rect = SkRect::MakeWH((SkScalar)drawn->width(), (SkScalar)drawn->height());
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
                skb_mix(sp, skb_blend_mode(shadowBlend));
                fc->drawImage(drawn, 0, 0, SkSamplingOptions(), &sp);
            } else {
                fc->drawImage(drawn, 0, 0, SkSamplingOptions(), &sp);
                fc->drawImage(drawn, 0, 0, SkSamplingOptions(), nullptr);
            }
            if (sk_sp<SkImage> result = filtered->makeImageSnapshot()) {
                drawResult(s, result, open.x, open.y, alpha, mode);
                return skb_keep_image(s, result, open.x, open.y, outX, outY, outW, outH);
            }
        }
    }
    s->canvas->save();
    s->canvas->resetMatrix();
    s->canvas->translate((SkScalar)open.x, (SkScalar)open.y);
    int outerMode = skb_blend_mode(mode);
    if (only) {
        SkPaint p;
        p.setAlphaf(alpha);
        skb_mix(p, outerMode);
        p.setImageFilter(cast);
        s->canvas->drawImage(drawn, 0, 0, SkSamplingOptions(), &p);
    } else {
        bool layered = alpha < 1 || outerMode != (int)SkBlendMode::kSrcOver || above;
        if (layered) {
            SkPaint group;
            group.setAlphaf(alpha);
            skb_mix(group, outerMode);
            s->canvas->saveLayer(&rect, &group);
        }
        SkPaint shadowPaint;
        shadowPaint.setImageFilter(cast);
        if (above) {
            s->canvas->drawImage(drawn, 0, 0, SkSamplingOptions(), nullptr);
            skb_mix(shadowPaint, skb_blend_mode(shadowBlend));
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

void skb_offscreen_end_shadow(skb_ctx *s, float dx, float dy, float sigma, float r, float g, float b, float a,
                              int shadowBlend, int options, float alpha, int mode) {
    skb_offscreen_end_shadow_keep(s, dx, dy, sigma, r, g, b, a, shadowBlend, options, alpha, mode, nullptr, nullptr, nullptr, nullptr);
}

void skb_offscreen_end_projected(skb_ctx *s, const double *affine, double xPerspective, double yPerspective,
                                 double depth, double originX, double originY, float alpha, int mode) {
    if (s->offscreens.empty()) return;
    skb_ctx::Offscreen open = s->offscreens.back();
    s->offscreens.pop_back();
    sk_sp<SkImage> drawn = open.surface->makeImageSnapshot();
    s->canvas = open.parent;
    s->offsetX -= open.x;
    s->offsetY -= open.y;
    if (!drawn) return;
    SkMatrix total = s->canvas->getTotalMatrix(), inverse;
    if (!total.invert(&inverse)) return;
    float w = (float)drawn->width(), h = (float)drawn->height();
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
    skb_mix(p, skb_blend_mode(mode));
    s->canvas->save();
    s->canvas->resetMatrix();
    s->canvas->concat(warp);
    s->canvas->drawImage(drawn, 0, 0, SkSamplingOptions(SkFilterMode::kLinear), &p);
    s->canvas->restore();
}

void skb_clip_mask_end(skb_ctx *s) {
    if (s->offscreens.empty()) return;
    skb_ctx::Offscreen open = s->offscreens.back();
    s->offscreens.pop_back();
    sk_sp<SkImage> drawn = open.surface->makeImageSnapshot();
    s->canvas = open.parent;
    s->offsetX -= open.x;
    s->offsetY -= open.y;
    SkMatrix total = s->canvas->getTotalMatrix();
    s->canvas->resetMatrix();
    if (drawn) {
        s->canvas->clipShader(drawn->makeShader(SkTileMode::kDecal, SkTileMode::kDecal, SkSamplingOptions(),
                                                SkMatrix::Translate((SkScalar)open.x, (SkScalar)open.y)));
    } else {
        s->canvas->clipRect(SkRect::MakeEmpty());
    }
    s->canvas->setMatrix(total);
}

void skb_mask_begin(skb_ctx *s) {
    SkPaint p;
    p.setBlendMode(SkBlendMode::kDstIn);
    s->canvas->saveLayer(nullptr, &p);
}

void skb_fill(skb_ctx *s, int evenOdd, float r, float g, float b, float a) {
    s->path.setFillType(evenOdd ? SkPathFillType::kEvenOdd : SkPathFillType::kWinding);
    s->canvas->drawPath(s->path.snapshot(), painting(s, r, g, b, a));
}

void skb_stroke(skb_ctx *s, float width, int cap, int join, float miter, const float *dash, int dashCount,
                float phase, float r, float g, float b, float a) {
    SkPaint p = painting(s, r, g, b, a);
    p.setStyle(SkPaint::kStroke_Style);
    p.setStrokeWidth(width);
    p.setStrokeCap(cap == 1 ? SkPaint::kRound_Cap : cap == 2 ? SkPaint::kSquare_Cap : SkPaint::kButt_Cap);
    p.setStrokeJoin(join == 1 ? SkPaint::kRound_Join : join == 2 ? SkPaint::kBevel_Join : SkPaint::kMiter_Join);
    p.setStrokeMiter(miter);
    if (dashCount >= 2) p.setPathEffect(SkDashPathEffect::Make(SkSpan<const SkScalar>(dash, (size_t)(dashCount & ~1)), phase));
    s->canvas->drawPath(s->path.snapshot(), p);
}

void skb_rect(skb_ctx *s, float x, float y, float w, float h, float r, float g, float b, float a) {
    s->canvas->drawRect(SkRect::MakeXYWH(x, y, w, h), painting(s, r, g, b, a));
}

void skb_oval(skb_ctx *s, float x, float y, float w, float h, float r, float g, float b, float a) {
    s->canvas->drawOval(SkRect::MakeXYWH(x, y, w, h), skb_paint(s, r, g, b, a));
}

void skb_line(skb_ctx *s, float x0, float y0, float x1, float y1, float width, int cap, float r, float g, float b, float a) {
    SkPaint p = skb_paint(s, r, g, b, a);
    p.setStyle(SkPaint::kStroke_Style);
    p.setStrokeWidth(width);
    p.setStrokeCap(cap == 1 ? SkPaint::kRound_Cap : cap == 2 ? SkPaint::kSquare_Cap : SkPaint::kButt_Cap);
    s->canvas->drawLine(x0, y0, x1, y1, p);
}

void skb_clip(skb_ctx *s, int evenOdd, int antialias) {
    s->path.setFillType(evenOdd ? SkPathFillType::kEvenOdd : SkPathFillType::kWinding);
    s->canvas->clipPath(s->path.snapshot(), antialias != 0);
}

void skb_clip_rect(skb_ctx *s, float x, float y, float w, float h, int antialias) {
    s->canvas->clipRect(SkRect::MakeXYWH(x, y, w, h), SkClipOp::kIntersect, antialias != 0);
}

void skb_glyphs(skb_ctx *s, int font, const uint16_t *glyphs, const double *positions, int count, float x, float y,
                float r, float g, float b, float a) {
    if (!s || font < 1 || font > (int)s->fonts.size() || count <= 0) return;
    static thread_local std::vector<SkPoint> points;
    points.resize((size_t)count);
    for (int i = 0; i < count; i++) points[(size_t)i] = SkPoint::Make((float)positions[i * 2], (float)positions[i * 2 + 1]);
    s->canvas->drawGlyphs(SkSpan<const SkGlyphID>(glyphs, (size_t)count), SkSpan<const SkPoint>(points.data(), (size_t)count),
                          SkPoint::Make(x, y), s->fonts[(size_t)(font - 1)], painting(s, r, g, b, a));
}

int skb_image_make(skb_ctx *s, const void *rgba, int width, int height, size_t rowBytes, int space) {
    SkImageInfo info = SkImageInfo::Make(width, height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, skb_color_space(space));
    sk_sp<SkImage> raster = SkImages::RasterFromPixmapCopy(SkPixmap(info, rgba, rowBytes));
    if (!raster) return 0;
    sk_sp<SkImage> texture = SkImages::TextureFromImage(s->context.get(), raster.get());
    int id = s->nextImage++;
    s->images[id] = texture ? texture : raster;
    return id;
}

int skb_picture_make(skb_ctx *s, const void *rgba, int width, int height, size_t rowBytes, int space) {
    SkImageInfo info = SkImageInfo::Make(width, height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, skb_color_space(space));
    sk_sp<SkImage> raster = SkImages::RasterFromPixmapCopy(SkPixmap(info, rgba, rowBytes));
    if (!raster) return 0;
    sk_sp<SkImage> texture = SkImages::TextureFromImage(s->context.get(), raster.get(), skgpu::Mipmapped::kYes);
    int id = s->nextImage++;
    s->images[id] = texture ? texture : raster;
    return id;
}

void skb_image_draw(skb_ctx *s, int image, float x, float y, float width, float height, float alpha) {
    auto found = s->images.find(image);
    if (found == s->images.end()) return;
    s->canvas->save();
    s->canvas->resetMatrix();
    SkPaint p;
    p.setAlphaf(alpha);
    skb_mix(p, s->mode);
    s->canvas->drawImageRect(found->second, SkRect::MakeXYWH(x - s->offsetX, y - s->offsetY, width, height), SkSamplingOptions(), &p);
    s->canvas->restore();
}

void skb_image_draw_part(skb_ctx *s, int image, int sx, int sy, int sw, int sh, float x, float y, float w,
                         float h, float alpha, int quality, int antialias, float tintR, float tintG, float tintB,
                         float tintA, float tileW, float tileH) {
    auto found = s->images.find(image);
    if (found == s->images.end()) return;
    sk_sp<SkImage> picture = found->second;
    SkIRect part = sw > 0 ? SkIRect::MakeXYWH(sx, sy, sw, sh) : picture->bounds();
    if (!part.intersect(picture->bounds())) return;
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
    skb_mix(p, s->mode);
    if (tintA >= 0) p.setColorFilter(SkColorFilters::Blend(SkColor4f{tintR, tintG, tintB, tintA}, nullptr, SkBlendMode::kSrcIn));
    SkRect area = SkRect::MakeXYWH(x, y, w, h);
    if (s->shader && tintA < 0 && tileW <= 0) {
        sk_sp<SkImage> cut = part == picture->bounds() ? picture : SkImages::SubsetTextureFrom(s->context.get(), picture.get(), part);
        if (!cut) return;
        SkMatrix place = SkMatrix::RectToRect(SkRect::MakeWH((SkScalar)part.width(), (SkScalar)part.height()), area);
        sk_sp<SkShader> maskShader = cut->makeShader(SkTileMode::kClamp, SkTileMode::kClamp, sampling, place);
        if (maskShader) {
            p.setShader(SkShaders::Blend(SkBlendMode::kDstIn, s->shader, maskShader));
            s->canvas->drawRect(area, p);
            return;
        }
    }
    if (tileW > 0 && tileH > 0) {
        sk_sp<SkImage> cut = part == picture->bounds() ? picture : SkImages::SubsetTextureFrom(s->context.get(), picture.get(), part);
        if (!cut) return;
        SkMatrix tiles = SkMatrix::Translate(x, y);
        tiles.preScale(tileW / part.width(), tileH / part.height());
        p.setShader(cut->makeShader(SkTileMode::kRepeat, SkTileMode::kRepeat, sampling, tiles));
        s->canvas->drawRect(area, p);
        return;
    }
    SkMatrix total = s->canvas->getTotalMatrix();
    if (antialias == 0 && total.isScaleTranslate()) {
        SkRect device = total.mapRect(area).makeInset(0.001f, 0.001f);
        SkMatrix inverse;
        if (total.invert(&inverse)) {
            sk_sp<SkImage> cut = part == picture->bounds() ? picture : SkImages::SubsetTextureFrom(s->context.get(), picture.get(), part);
            if (!cut) return;
            SkMatrix place = SkMatrix::RectToRect(SkRect::MakeWH((SkScalar)part.width(), (SkScalar)part.height()), area);
            p.setShader(cut->makeShader(SkTileMode::kClamp, SkTileMode::kClamp, sampling, place));
            s->canvas->drawRect(inverse.mapRect(SkRect::Make(device.roundOut())), p);
            return;
        }
    }
    s->canvas->drawImageRect(picture, SkRect::Make(part), area, sampling, &p, SkCanvas::kStrict_SrcRectConstraint);
}

void skb_image_draw_nine(skb_ctx *s, int image, int left, int top, int right, int bottom, float x, float y,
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
    skb_mix(p, s->mode);
    if (tintA >= 0) p.setColorFilter(SkColorFilters::Blend(SkColor4f{tintR, tintG, tintB, tintA}, nullptr, SkBlendMode::kSrcIn));
    s->canvas->drawImageLattice(picture, lattice, SkRect::MakeXYWH(x, y, w, h),
                                quality == 0 ? SkFilterMode::kNearest : SkFilterMode::kLinear, &p);
}

void skb_image_free(skb_ctx *s, int image) {
    if (s) s->images.erase(image);
}

} // extern "C"

#else

// Built without Skia: every function is a no-op and skb_available() returns 0.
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
int skb_draw_dwrite_layout(skb_ctx *, void *, float, float, float, float, float, float, const skb_text_color_run *, int) { return 0; }
}

#endif
