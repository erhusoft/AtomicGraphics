// Windows Direct3D 12 + DirectWrite backend for CSkia. Portable Ganesh/SkCanvas operations live in CSkia_common.cpp.
#include "CSkiaInternal.h"

#if defined(_WIN32) && __has_include("include/core/SkCanvas.h") && defined(SK_DIRECT3D)
#include "include/core/SkFontMetrics.h"
#include "include/core/SkFontMgr.h"
#include "include/gpu/ganesh/d3d/GrD3DBackendContext.h"
#include "include/gpu/ganesh/d3d/GrD3DDirectContext.h"
#include "include/ports/SkTypeface_win.h"
#include "src/ports/SkTypeface_win_dw.h"
#include <atomic>
#include <unordered_map>

struct skb_platform {
    gr_cp<IDXGIAdapter1> adapter;
    gr_cp<ID3D12Device> device;
    gr_cp<ID3D12CommandQueue> queue;
    sk_sp<SkFontMgr> fontMgr;
    gr_cp<IDWriteFactory> dwriteFactory;
    std::unordered_map<IDWriteFontFace *, std::pair<gr_cp<IDWriteFontFace>, sk_sp<SkTypeface>>> dwriteFaces;
};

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

    s->platform->adapter.reset(GrSafeComAddRef(adapter));
    s->platform->device.reset(dev);
    s->platform->queue.reset(queue);

    GrD3DBackendContext backend = {};
    backend.fAdapter = s->platform->adapter;
    backend.fDevice = s->platform->device;
    backend.fQueue = s->platform->queue;

    s->context = GrDirectContexts::MakeD3D(backend);
    if (!s->context) {
        s->platform->queue.reset();
        s->platform->device.reset();
        s->platform->adapter.reset();
        return false;
    }

    SkImageInfo info = SkImageInfo::Make(width, height, kRGBA_8888_SkColorType, kPremul_SkAlphaType, SkColorSpace::MakeSRGB());
    s->surface = SkSurfaces::RenderTarget(s->context.get(), skgpu::Budgeted::kNo, info, msaa,
                                          kTopLeft_GrSurfaceOrigin, &skb_surface_props());
    if (!s->surface) {
        skb_release_common(s, true);
        s->platform->queue.reset();
        s->platform->device.reset();
        s->platform->adapter.reset();
        return false;
    }

    // Health probe: some virtualized WDDM drivers (e.g. Parallels Display Adapter) accept
    // D3D12CreateDevice(FL_11_0) but fail on the first submission with DXGI_ERROR_DRIVER_INTERNAL_ERROR.
    s->surface->getCanvas()->clear(SK_ColorTRANSPARENT);
    s->context->flushAndSubmit(s->surface.get(), GrSyncCpu::kYes);
    if (s->context->abandoned() || FAILED(s->platform->device->GetDeviceRemovedReason())) {
        skb_release_common(s, true);
        s->platform->queue.reset();
        s->platform->device.reset();
        s->platform->adapter.reset();
        return false;
    }

    return true;
}

extern "C" {

skb_ctx *skb_create(int width, int height, int msaa) {
    if (width <= 0 || height <= 0) return nullptr;
    IDXGIFactory4 *factory = nullptr;
    if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory))) || !factory) return nullptr;

    char warpBuf[8] = {};
    DWORD warpLen = GetEnvironmentVariableA("ATOMIC_SKIA_WARP", warpBuf, (DWORD)sizeof(warpBuf));
    bool useWarpOnly = warpLen == 1 && warpBuf[0] == '1';

    auto *s = new skb_ctx();
    s->platform = new skb_platform();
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
        delete s->platform;
        delete s;
        return nullptr;
    }
    s->platform->fontMgr = SkFontMgr_New_DirectWrite();
    IDWriteFactory *dwFactory = nullptr;
    if (SUCCEEDED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
                                      reinterpret_cast<IUnknown **>(&dwFactory))) && dwFactory) {
        s->platform->dwriteFactory.reset(dwFactory);
    }
    s->canvas = s->surface->getCanvas();
    return s;
}

void skb_destroy(skb_ctx *s) {
    if (!s) return;
    skb_release_common(s, true);
    delete s->platform;
    delete s;
}

int skb_text(skb_ctx *s, const char *utf8, size_t length, const char *fontName, int monospaced, float size, float weight,
             int italic, float x, float y, float w, float h, int align, float r, float g, float b, float a) {
    (void)h;
    if (!s || !s->canvas || !s->platform || !s->platform->fontMgr || !utf8 || length == 0 || size <= 0.0f) return 0;

    int styleWeight = SkFontStyle::kNormal_Weight;
    if (weight <= -0.6f) styleWeight = SkFontStyle::kThin_Weight;
    else if (weight <= -0.25f) styleWeight = SkFontStyle::kLight_Weight;
    else if (weight >= 0.55f) styleWeight = SkFontStyle::kBlack_Weight;
    else if (weight >= 0.35f) styleWeight = SkFontStyle::kBold_Weight;
    else if (weight >= 0.15f) styleWeight = SkFontStyle::kSemiBold_Weight;

    SkFontStyle style(styleWeight, SkFontStyle::kNormal_Width,
                      italic ? SkFontStyle::kItalic_Slant : SkFontStyle::kUpright_Slant);

    const char *family = (fontName && fontName[0] != '\0') ? fontName : (monospaced ? "Consolas" : "Segoe UI");
    sk_sp<SkTypeface> typeface = s->platform->fontMgr->matchFamilyStyle(family, style);
    if (!typeface) typeface = s->platform->fontMgr->matchFamilyStyle("Arial", style);
    if (!typeface) typeface = s->platform->fontMgr->legacyMakeTypeface(nullptr, style);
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

    s->canvas->drawSimpleText(utf8, length, SkTextEncoding::kUTF8, left, y + ascent, font, skb_paint(s, r, g, b, a));
    return 1;
}

namespace {

struct SkbColorEffect final : public IUnknown {
    std::atomic<ULONG> refs{1};
    float r, g, b, a;

    SkbColorEffect(float r, float g, float b, float a) : r(r), g(g), b(b), a(a) {}

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
        if (!ppv) return E_POINTER;
        if (riid == __uuidof(IUnknown)) {
            *ppv = static_cast<IUnknown *>(this);
            AddRef();
            return S_OK;
        }
        *ppv = nullptr;
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
    ULONG STDMETHODCALLTYPE Release() override {
        ULONG remaining = --refs;
        if (remaining == 0) delete this;
        return remaining;
    }
};

struct SkbDWriteRenderer final : public IDWriteTextRenderer {
    skb_ctx *ctx;
    float defaultR, defaultG, defaultB, defaultA;
    std::vector<SkPoint> positions;

    SkbDWriteRenderer(skb_ctx *ctx, float r, float g, float b, float a)
        : ctx(ctx), defaultR(r), defaultG(g), defaultB(b), defaultA(a) {}

    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void **ppv) override {
        if (!ppv) return E_POINTER;
        if (riid == __uuidof(IUnknown) || riid == __uuidof(IDWritePixelSnapping) || riid == __uuidof(IDWriteTextRenderer)) {
            *ppv = static_cast<IDWriteTextRenderer *>(this);
            return S_OK;
        }
        *ppv = nullptr;
        return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return 1; }
    ULONG STDMETHODCALLTYPE Release() override { return 1; }

    HRESULT STDMETHODCALLTYPE IsPixelSnappingDisabled(void *, BOOL *isDisabled) noexcept override {
        if (!isDisabled) return E_POINTER;
        *isDisabled = FALSE;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetCurrentTransform(void *, DWRITE_MATRIX *transform) noexcept override {
        if (!transform) return E_POINTER;
        SkMatrix m = ctx->canvas->getTotalMatrix();
        transform->m11 = m.getScaleX();
        transform->m12 = m.getSkewY();
        transform->m21 = m.getSkewX();
        transform->m22 = m.getScaleY();
        transform->dx = m.getTranslateX();
        transform->dy = m.getTranslateY();
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE GetPixelsPerDip(void *, FLOAT *pixelsPerDip) noexcept override {
        if (!pixelsPerDip) return E_POINTER;
        *pixelsPerDip = 1.0f;
        return S_OK;
    }

    void resolveColor(IUnknown *effect, float &r, float &g, float &b, float &a) const {
        if (effect) {
            auto *ce = static_cast<SkbColorEffect *>(effect);
            r = ce->r; g = ce->g; b = ce->b; a = ce->a;
        } else {
            r = defaultR; g = defaultG; b = defaultB; a = defaultA;
        }
    }

    sk_sp<SkTypeface> typefaceFor(IDWriteFontFace *fontFace) {
        if (!fontFace || !ctx->platform || !ctx->platform->dwriteFactory) return nullptr;
        auto &cache = ctx->platform->dwriteFaces;
        auto found = cache.find(fontFace);
        if (found != cache.end()) return found->second.second;
        if (cache.size() >= 512) cache.clear();
        sk_sp<DWriteFontTypeface> made = DWriteFontTypeface::Make(
            ctx->platform->dwriteFactory.get(), fontFace, nullptr, nullptr, nullptr, SkFontArguments::Palette{});
        if (!made) return nullptr;
        gr_cp<IDWriteFontFace> retained(GrSafeComAddRef(fontFace));
        sk_sp<SkTypeface> base = made;
        cache.emplace(fontFace, std::make_pair(std::move(retained), base));
        return base;
    }

    HRESULT STDMETHODCALLTYPE DrawGlyphRun(
        void *, FLOAT baselineOriginX, FLOAT baselineOriginY, DWRITE_MEASURING_MODE,
        DWRITE_GLYPH_RUN const *glyphRun, DWRITE_GLYPH_RUN_DESCRIPTION const *,
        IUnknown *clientDrawingEffect) noexcept override {
        if (!glyphRun || !glyphRun->fontFace || glyphRun->glyphCount == 0) return S_OK;
        sk_sp<SkTypeface> typeface = typefaceFor(glyphRun->fontFace);
        if (!typeface) return E_FAIL;

        SkFont font(typeface, glyphRun->fontEmSize);
        font.setEdging(SkFont::Edging::kAntiAlias);
        font.setSubpixel(true);
        font.setHinting(SkFontHinting::kNormal);

        positions.resize(glyphRun->glyphCount);
        float curX = baselineOriginX;
        float curY = baselineOriginY;
        bool rtl = (glyphRun->bidiLevel & 1) != 0;
        for (UINT32 i = 0; i < glyphRun->glyphCount; ++i) {
            float adv = glyphRun->glyphAdvances ? glyphRun->glyphAdvances[i] : 0.0f;
            float offX = glyphRun->glyphOffsets ? glyphRun->glyphOffsets[i].advanceOffset : 0.0f;
            float offY = glyphRun->glyphOffsets ? glyphRun->glyphOffsets[i].ascenderOffset : 0.0f;
            if (rtl) curX -= adv;
            positions[i] = SkPoint::Make(curX + (rtl ? -offX : offX), curY - offY);
            if (!rtl) curX += adv;
        }

        float cr, cg, cb, ca;
        resolveColor(clientDrawingEffect, cr, cg, cb, ca);
        ctx->canvas->drawGlyphs(
            SkSpan<const SkGlyphID>(glyphRun->glyphIndices, glyphRun->glyphCount),
            SkSpan<const SkPoint>(positions.data(), glyphRun->glyphCount),
            SkPoint::Make(0, 0), font, skb_paint(ctx, cr, cg, cb, ca));
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE DrawUnderline(
        void *, FLOAT baselineOriginX, FLOAT baselineOriginY,
        DWRITE_UNDERLINE const *underline, IUnknown *clientDrawingEffect) noexcept override {
        if (!underline || underline->width <= 0.0f || underline->thickness <= 0.0f) return S_OK;
        float cr, cg, cb, ca;
        resolveColor(clientDrawingEffect, cr, cg, cb, ca);
        SkRect rect = SkRect::MakeXYWH(baselineOriginX, baselineOriginY + underline->offset,
                                       underline->width, underline->thickness);
        ctx->canvas->drawRect(rect, skb_paint(ctx, cr, cg, cb, ca));
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE DrawStrikethrough(
        void *, FLOAT baselineOriginX, FLOAT baselineOriginY,
        DWRITE_STRIKETHROUGH const *strikethrough, IUnknown *clientDrawingEffect) noexcept override {
        if (!strikethrough || strikethrough->width <= 0.0f || strikethrough->thickness <= 0.0f) return S_OK;
        float cr, cg, cb, ca;
        resolveColor(clientDrawingEffect, cr, cg, cb, ca);
        SkRect rect = SkRect::MakeXYWH(baselineOriginX, baselineOriginY + strikethrough->offset,
                                       strikethrough->width, strikethrough->thickness);
        ctx->canvas->drawRect(rect, skb_paint(ctx, cr, cg, cb, ca));
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE DrawInlineObject(
        void *clientDrawingContext, FLOAT originX, FLOAT originY, IDWriteInlineObject *inlineObject,
        BOOL isSideways, BOOL isRightToLeft, IUnknown *clientDrawingEffect) noexcept override {
        if (!inlineObject) return S_OK;
        return inlineObject->Draw(clientDrawingContext, this, originX, originY,
                                  isSideways, isRightToLeft, clientDrawingEffect);
    }
};

} // namespace

int skb_draw_dwrite_layout(skb_ctx *s, void *dwriteTextLayout, float x, float y,
                           float r, float g, float b, float a,
                           const skb_text_color_run *runs, int runCount) {
    if (!s || !s->canvas || !s->platform || !s->platform->dwriteFactory || !dwriteTextLayout) return 0;
    auto *layout = static_cast<IDWriteTextLayout *>(dwriteTextLayout);
    std::vector<SkbColorEffect *> effects;
    if (runs && runCount > 0) {
        effects.reserve((size_t)runCount);
        for (int i = 0; i < runCount; ++i) {
            auto *ce = new SkbColorEffect(runs[i].r, runs[i].g, runs[i].b, runs[i].a);
            effects.push_back(ce);
            layout->SetDrawingEffect(ce, DWRITE_TEXT_RANGE{runs[i].location, runs[i].length});
        }
    }
    SkbDWriteRenderer renderer(s, r, g, b, a);
    HRESULT hr = layout->Draw(nullptr, &renderer, x, y);
    if (runs && runCount > 0) {
        for (int i = 0; i < runCount; ++i) {
            layout->SetDrawingEffect(nullptr, DWRITE_TEXT_RANGE{runs[i].location, runs[i].length});
            effects[(size_t)i]->Release();
        }
    }
    return SUCCEEDED(hr) ? 1 : 0;
}

// Metal / presentation / Phase 3 platform hooks not applicable on D3D12 Phase 0-2.
skb_ctx *skb_create_with(void *, void *) { return nullptr; }
int skb_begin_drawable(skb_ctx *, void *, double, float, float, float, float) { return 0; }
void skb_present(skb_ctx *) {}
void skb_present_read(skb_ctx *, void *, size_t) {}
int skb_back_show(skb_ctx *, int, void *, void *, size_t) { return 0; }
const void *skb_offscreen_texture(skb_ctx *, int *, int *, int *, int *) { return nullptr; }
void skb_offscreen_end_mtl(skb_ctx *, const void *, int, int, float, float, float, float, float, int) {}
int skb_offscreen_end_mtl_keep(skb_ctx *, const void *, int, int, float, float, float, float, float, int, float *, float *, float *, float *) { return 0; }
int skb_shader_mtl(skb_ctx *, const void *, int, int, int, int, int) { return 0; }
int skb_font(skb_ctx *, const void *) { return 0; }

} // extern "C"

#endif
