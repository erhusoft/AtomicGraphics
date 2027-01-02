// Windows Direct3D 12 + DirectWrite backend for CSkia. Portable Ganesh/SkCanvas operations live in CSkia_common.cpp.
#include "CSkiaInternal.h"

#if defined(_WIN32) && __has_include("include/core/SkCanvas.h") && defined(SK_DIRECT3D)
#include "include/core/SkFontMetrics.h"
#include "include/core/SkFontMgr.h"
#include "include/gpu/ganesh/d3d/GrD3DBackendContext.h"
#include "include/gpu/ganesh/d3d/GrD3DDirectContext.h"
#include "include/ports/SkTypeface_win.h"

struct skb_platform {
    gr_cp<IDXGIAdapter1> adapter;
    gr_cp<ID3D12Device> device;
    gr_cp<ID3D12CommandQueue> queue;
    sk_sp<SkFontMgr> fontMgr;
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

// Metal / presentation / Phase 2-3 platform hooks not applicable on D3D12 Phase 0-1.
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
