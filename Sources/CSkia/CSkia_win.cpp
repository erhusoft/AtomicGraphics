// Drawing with Skia on Windows through Direct3D 12 (Ganesh) and DirectWrite (Phase 0).
// Built without Skia (Scripts/build-skia-win.ps1 or ATOMIC_SKIA_PATH), every function is a no-op and
// `skb_available` returns 0 so Windows builds keep using Direct2D unchanged.
#if defined(_WIN32)
#include "CSkia.h"

#if __has_include("include/core/SkCanvas.h") && defined(SK_DIRECT3D)

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include "include/core/SkCanvas.h"
#include "include/core/SkColorSpace.h"
#include "include/core/SkFont.h"
#include "include/core/SkFontMetrics.h"
#include "include/core/SkFontMgr.h"
#include "include/core/SkPaint.h"
#include "include/core/SkPathBuilder.h"
#include "include/core/SkSurface.h"
#include "include/core/SkTypeface.h"
#include "include/effects/SkDashPathEffect.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/SkSurfaceGanesh.h"
#include "include/gpu/ganesh/d3d/GrD3DBackendContext.h"
#include "include/gpu/ganesh/d3d/GrD3DDirectContext.h"
#include "include/ports/SkTypeface_win.h"

#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

struct skb_ctx {
    gr_cp<IDXGIAdapter1> adapter;
    gr_cp<ID3D12Device> device;
    gr_cp<ID3D12CommandQueue> queue;
    sk_sp<GrDirectContext> context;
    sk_sp<SkSurface> surface;
    sk_sp<SkFontMgr> fontMgr;
    SkCanvas *canvas = nullptr;
    SkPathBuilder path;
    int mode = (int)SkBlendMode::kSrcOver;
    int width = 0;
    int height = 0;
};

static SkPaint makePaint(skb_ctx *s, float r, float g, float b, float a) {
    SkPaint p;
    p.setAntiAlias(true);
    p.setColor4f(SkColor4f{r, g, b, a}, SkColorSpace::MakeSRGB().get());
    int mode = (s && s->mode >= 0 && s->mode <= (int)SkBlendMode::kLastMode) ? s->mode : (int)SkBlendMode::kSrcOver;
    p.setBlendMode((SkBlendMode)mode);
    return p;
}

static bool initContextForAdapter(IDXGIAdapter1 *adapter, int width, int height, int msaa, skb_ctx *s) {
    ID3D12Device *dev = nullptr;
    if (FAILED(D3D12CreateDevice(adapter, D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&dev))) || !dev) {
        return false;
    }

    D3D12_COMMAND_QUEUE_DESC qDesc = {};
    qDesc.Type = D3D12_COMMAND_LIST_TYPE_DIRECT;
    qDesc.Priority = D3D12_COMMAND_QUEUE_PRIORITY_NORMAL;
    qDesc.Flags = D3D12_COMMAND_QUEUE_FLAG_NONE;
    qDesc.NodeMask = 0;

    ID3D12CommandQueue *queue = nullptr;
    if (FAILED(dev->CreateCommandQueue(&qDesc, IID_PPV_ARGS(&queue))) || !queue) {
        dev->Release();
        return false;
    }

    s->adapter.reset(GrSafeComAddRef(adapter));
    s->device.reset(dev);
    s->queue.reset(queue);

    GrD3DBackendContext backend = {};
    backend.fAdapter = s->adapter;
    backend.fDevice = s->device;
    backend.fQueue = s->queue;

    s->context = GrDirectContexts::MakeD3D(backend);
    if (!s->context) {
        s->queue.reset();
        s->device.reset();
        s->adapter.reset();
        return false;
    }

    SkImageInfo info = SkImageInfo::Make(width, height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB());
    SkSurfaceProps props(0, kUnknown_SkPixelGeometry);
    s->surface = SkSurfaces::RenderTarget(s->context.get(), skgpu::Budgeted::kNo, info, msaa, kTopLeft_GrSurfaceOrigin, &props);
    if (!s->surface) {
        s->context->releaseResourcesAndAbandonContext();
        s->context.reset();
        s->queue.reset();
        s->device.reset();
        s->adapter.reset();
        return false;
    }

    // Health probe: some virtualized WDDM drivers (e.g. Parallels Display Adapter) accept
    // D3D12CreateDevice(FL_11_0) but fail on the first command submission with
    // DXGI_ERROR_DRIVER_INTERNAL_ERROR. Verify a minimal clear+submit before accepting the adapter.
    s->surface->getCanvas()->clear(SK_ColorTRANSPARENT);
    s->context->flushAndSubmit(s->surface.get(), GrSyncCpu::kYes);
    if (s->context->abandoned() || FAILED(s->device->GetDeviceRemovedReason())) {
        s->surface.reset();
        s->context->releaseResourcesAndAbandonContext();
        s->context.reset();
        s->queue.reset();
        s->device.reset();
        s->adapter.reset();
        return false;
    }

    return true;
}

extern "C" {

int skb_available(void) { return 1; }

skb_ctx *skb_create(int width, int height, int msaa) {
    if (width <= 0 || height <= 0) return nullptr;
    IDXGIFactory4 *factory = nullptr;
    if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory))) || !factory) return nullptr;

    char warpBuf[8] = {};
    DWORD warpLen = GetEnvironmentVariableA("ATOMIC_SKIA_WARP", warpBuf, (DWORD)sizeof(warpBuf));
    bool useWarpOnly = warpLen == 1 && warpBuf[0] == '1';

    auto *s = new skb_ctx();
    s->width = width;
    s->height = height;
    bool ok = false;

    if (!useWarpOnly) {
        for (UINT idx = 0; !ok; ++idx) {
            IDXGIAdapter1 *cand = nullptr;
            if (factory->EnumAdapters1(idx, &cand) == DXGI_ERROR_NOT_FOUND) break;
            if (!cand) continue;
            DXGI_ADAPTER_DESC1 desc = {};
            cand->GetDesc1(&desc);
            if ((desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) == 0) {
                ok = initContextForAdapter(cand, width, height, msaa, s);
            }
            cand->Release();
        }
    }

    if (!ok) {
        IDXGIAdapter1 *warp = nullptr;
        if (SUCCEEDED(factory->EnumWarpAdapter(IID_PPV_ARGS(&warp))) && warp) {
            ok = initContextForAdapter(warp, width, height, msaa, s);
            warp->Release();
        }
    }
    factory->Release();

    if (!ok) {
        delete s;
        return nullptr;
    }
    s->fontMgr = SkFontMgr_New_DirectWrite();
    s->canvas = s->surface->getCanvas();
    return s;
}

void skb_destroy(skb_ctx *s) {
    if (!s) return;
    s->canvas = nullptr;
    s->surface.reset();
    if (s->context) {
        s->context->flushAndSubmit(GrSyncCpu::kYes);
        s->context->releaseResourcesAndAbandonContext();
        s->context.reset();
    }
    s->fontMgr.reset();
    s->queue.reset();
    s->device.reset();
    s->adapter.reset();
    delete s;
}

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
    if (!s || !s->context || !s->surface) return;
    s->context->flushAndSubmit(s->surface.get(), wait ? GrSyncCpu::kYes : GrSyncCpu::kNo);
}

int skb_read(skb_ctx *s, void *rgba, size_t rowBytes) {
    if (!s || !s->surface || !rgba) return 0;
    SkImageInfo info = SkImageInfo::Make(s->width, s->height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB());
    return s->surface->readPixels(info, rgba, rowBytes, 0, 0) ? 1 : 0;
}

void skb_clear(skb_ctx *s) {
    if (s && s->canvas) s->canvas->clear(SK_ColorTRANSPARENT);
}

void skb_save(skb_ctx *s) {
    if (s && s->canvas) s->canvas->save();
}

void skb_restore(skb_ctx *s) {
    if (s && s->canvas) s->canvas->restore();
}

int skb_save_count(skb_ctx *s) {
    return (s && s->canvas) ? s->canvas->getSaveCount() : 0;
}

void skb_restore_to(skb_ctx *s, int count) {
    if (s && s->canvas) s->canvas->restoreToCount(count);
}

void skb_concat(skb_ctx *s, double a, double b, double c, double d, double tx, double ty) {
    if (!s || !s->canvas) return;
    SkMatrix m;
    m.setAll((SkScalar)a, (SkScalar)c, (SkScalar)tx,
             (SkScalar)b, (SkScalar)d, (SkScalar)ty,
             0, 0, 1);
    s->canvas->concat(m);
}

void skb_path_reset(skb_ctx *s) {
    if (s) s->path.reset();
}

void skb_path_move(skb_ctx *s, float x, float y) {
    if (s) s->path.moveTo(x, y);
}

void skb_path_line(skb_ctx *s, float x, float y) {
    if (s) s->path.lineTo(x, y);
}

void skb_path_quad(skb_ctx *s, float cx, float cy, float x, float y) {
    if (s) s->path.quadTo(cx, cy, x, y);
}

void skb_path_cubic(skb_ctx *s, float c1x, float c1y, float c2x, float c2y, float x, float y) {
    if (s) s->path.cubicTo(c1x, c1y, c2x, c2y, x, y);
}

void skb_path_close(skb_ctx *s) {
    if (s) s->path.close();
}

void skb_path_oval(skb_ctx *s, float x, float y, float w, float h) {
    if (s) s->path.addOval(SkRect::MakeXYWH(x, y, w, h));
}

void skb_blend(skb_ctx *s, int mode) {
    if (s) s->mode = mode;
}

void skb_fill(skb_ctx *s, int evenOdd, float r, float g, float b, float a) {
    if (!s || !s->canvas) return;
    SkPath path = s->path.snapshot();
    path.setFillType(evenOdd ? SkPathFillType::kEvenOdd : SkPathFillType::kWinding);
    s->canvas->drawPath(path, makePaint(s, r, g, b, a));
}

void skb_stroke(skb_ctx *s, float width, int cap, int join, float miter, const float *dash, int dashCount, float phase,
                float r, float g, float b, float a) {
    if (!s || !s->canvas) return;
    SkPaint p = makePaint(s, r, g, b, a);
    p.setStyle(SkPaint::kStroke_Style);
    p.setStrokeWidth(width);
    p.setStrokeCap(cap == 1 ? SkPaint::kRound_Cap : cap == 2 ? SkPaint::kSquare_Cap : SkPaint::kButt_Cap);
    p.setStrokeJoin(join == 1 ? SkPaint::kRound_Join : join == 2 ? SkPaint::kBevel_Join : SkPaint::kMiter_Join);
    p.setStrokeMiter(miter);
    if (dash && dashCount > 0) {
        p.setPathEffect(SkDashPathEffect::Make(SkSpan<const SkScalar>(dash, (size_t)dashCount), phase));
    }
    s->canvas->drawPath(s->path.snapshot(), p);
}

void skb_rect(skb_ctx *s, float x, float y, float w, float h, float r, float g, float b, float a) {
    if (s && s->canvas) s->canvas->drawRect(SkRect::MakeXYWH(x, y, w, h), makePaint(s, r, g, b, a));
}

void skb_oval(skb_ctx *s, float x, float y, float w, float h, float r, float g, float b, float a) {
    if (s && s->canvas) s->canvas->drawOval(SkRect::MakeXYWH(x, y, w, h), makePaint(s, r, g, b, a));
}

void skb_line(skb_ctx *s, float x0, float y0, float x1, float y1, float width, int cap, float r, float g, float b, float a) {
    if (!s || !s->canvas) return;
    SkPaint p = makePaint(s, r, g, b, a);
    p.setStyle(SkPaint::kStroke_Style);
    p.setStrokeWidth(width);
    p.setStrokeCap(cap == 1 ? SkPaint::kRound_Cap : cap == 2 ? SkPaint::kSquare_Cap : SkPaint::kButt_Cap);
    s->canvas->drawLine(x0, y0, x1, y1, p);
}

void skb_clip(skb_ctx *s, int evenOdd, int antialias) {
    if (!s || !s->canvas) return;
    SkPath path = s->path.snapshot();
    path.setFillType(evenOdd ? SkPathFillType::kEvenOdd : SkPathFillType::kWinding);
    s->canvas->clipPath(path, SkClipOp::kIntersect, antialias != 0);
}

void skb_clip_rect(skb_ctx *s, float x, float y, float w, float h, int antialias) {
    if (s && s->canvas) s->canvas->clipRect(SkRect::MakeXYWH(x, y, w, h), SkClipOp::kIntersect, antialias != 0);
}

int skb_text(skb_ctx *s, const char *utf8, size_t length, const char *fontName, int monospaced, float size, float weight,
             int italic, float x, float y, float w, float h, int align, float r, float g, float b, float a) {
    (void)h;
    if (!s || !s->canvas || !s->fontMgr || !utf8 || length == 0 || size <= 0.0f) return 0;

    // Map CoreText normalized weight [-1, 1] to DirectWrite / SkFontStyle weight [100, 900].
    int styleWeight = SkFontStyle::kNormal_Weight;
    if (weight <= -0.6f) styleWeight = SkFontStyle::kThin_Weight;
    else if (weight <= -0.25f) styleWeight = SkFontStyle::kLight_Weight;
    else if (weight >= 0.55f) styleWeight = SkFontStyle::kBlack_Weight;
    else if (weight >= 0.35f) styleWeight = SkFontStyle::kBold_Weight;
    else if (weight >= 0.15f) styleWeight = SkFontStyle::kSemiBold_Weight;

    SkFontStyle style(styleWeight, SkFontStyle::kNormal_Width,
                      italic ? SkFontStyle::kItalic_Slant : SkFontStyle::kUpright_Slant);

    const char *family = (fontName && fontName[0] != '\0') ? fontName : (monospaced ? "Consolas" : "Segoe UI");
    sk_sp<SkTypeface> typeface = s->fontMgr->matchFamilyStyle(family, style);
    if (!typeface) typeface = s->fontMgr->matchFamilyStyle("Arial", style);
    if (!typeface) typeface = s->fontMgr->legacyMakeTypeface(nullptr, style);
    if (!typeface) return 0;

    SkFont font(typeface, size);
    font.setEdging(SkFont::Edging::kAntiAlias);
    font.setSubpixel(true);
    font.setHinting(SkFontHinting::kNone);

    SkScalar lineWidth = font.measureText(utf8, length, SkTextEncoding::kUTF8);
    if (lineWidth > w + 0.5f) return 0;

    SkFontMetrics metrics = {};
    font.getMetrics(&metrics);
    float ascent = -metrics.fAscent;
    float left = align == 1 ? x + (w - lineWidth) * 0.5f : align == 2 ? x + w - lineWidth : x;

    s->canvas->drawSimpleText(utf8, length, SkTextEncoding::kUTF8, left, y + ascent, font, makePaint(s, r, g, b, a));
    return 1;
}

// Remaining Phase 1-3 APIs: safe stubs in Phase 0.
skb_ctx *skb_create_with(void *, void *) { return nullptr; }
int skb_begin_drawable(skb_ctx *, void *, double, float, float, float, float) { return 0; }
void skb_present(skb_ctx *) {}
void skb_present_read(skb_ctx *, void *, size_t) {}
int skb_back_make(skb_ctx *, int, int, int) { return 0; }
void skb_back_free(skb_ctx *, int) {}
int skb_back_begin(skb_ctx *, int, double) { return 0; }
int skb_back_show(skb_ctx *, int, void *, void *, size_t) { return 0; }
int skb_back_scroll(skb_ctx *, int, int, int, int, int, int, int) { return 0; }
int skb_back_read(skb_ctx *, int, void *, size_t) { return 0; }
void skb_save_layer(skb_ctx *, float, float, float, float, float) {}
void skb_save_layer_shadow(skb_ctx *, float, float, float, float, float, float, float, float, float, float, float, float) {}
void skb_shader_linear(skb_ctx *, float, float, float, float, const float *, const float *, int) {}
void skb_shader_radial(skb_ctx *, float, float, float, float, float, const float *, const float *, int) {}
void skb_shader_conic(skb_ctx *, float, float, float, const float *, const float *, int) {}
void skb_shader_clear(skb_ctx *) {}
void skb_paint_in(skb_ctx *, int) {}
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
int skb_font(skb_ctx *, const void *) { return 0; }
void skb_glyphs(skb_ctx *, int, const uint16_t *, const double *, int, float, float, float, float, float, float) {}
int skb_image_make(skb_ctx *, const void *, int, int, size_t, int) { return 0; }
int skb_picture_make(skb_ctx *, const void *, int, int, size_t, int) { return 0; }
void skb_image_draw(skb_ctx *, int, float, float, float, float, float) {}
void skb_image_draw_nine(skb_ctx *, int, int, int, int, int, float, float, float, float, float, int, float, float, float, float) {}
void skb_image_draw_part(skb_ctx *, int, int, int, int, int, float, float, float, float, float, int, int, float, float, float, float, float, float) {}
void skb_image_free(skb_ctx *, int) {}

} // extern "C"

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
int skb_picture_make(skb_ctx *, const void *, int, int, size_t, int) { return 0; }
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
int skb_font(skb_ctx *, const void *) { return 0; }
void skb_glyphs(skb_ctx *, int, const uint16_t *, const double *, int, float, float, float, float, float, float) {}
}

#endif
#endif // _WIN32
