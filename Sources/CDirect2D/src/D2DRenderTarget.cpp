#include "../internal/D2DInternal.h"
#include "../include/D2DRenderTarget.h"
#include <stdlib.h>
#include <mutex>
#include <unordered_map>
#include <vector>

#if defined(_WIN32)
#include <wincodec.h>
#include <objbase.h>

namespace {

struct SharedD2DDevice {
    ID3D11Device* d3dDevice = nullptr;
    ID3D11DeviceContext* d3dContext = nullptr;
    IDXGIDevice1* dxgiDevice = nullptr;
    IDXGIFactory2* dxgiFactory = nullptr;
    ID2D1Device* d2dDevice = nullptr;
    IDCompositionDevice* dcompDevice = nullptr;

    void reset() {
        if (dcompDevice) { dcompDevice->Release(); dcompDevice = nullptr; }
        if (d2dDevice) { d2dDevice->Release(); d2dDevice = nullptr; }
        if (dxgiFactory) { dxgiFactory->Release(); dxgiFactory = nullptr; }
        if (dxgiDevice) { dxgiDevice->Release(); dxgiDevice = nullptr; }
        if (d3dContext) { d3dContext->Release(); d3dContext = nullptr; }
        if (d3dDevice) { d3dDevice->Release(); d3dDevice = nullptr; }
    }

    bool ensure() {
        if (d2dDevice && dxgiFactory && d3dDevice) return true;
        reset();
        ID2D1Factory1* d2dFactory = D2DGetSharedFactory();
        if (!d2dFactory) return false;
        UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
        D3D_FEATURE_LEVEL levels[] = {
            D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0,
            D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0,
            D3D_FEATURE_LEVEL_9_3,  D3D_FEATURE_LEVEL_9_1
        };
        HRESULT hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags, levels, 6, D3D11_SDK_VERSION, &d3dDevice, nullptr, &d3dContext);
        if (FAILED(hr) || !d3dDevice) {
            hr = D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, flags, levels, 6, D3D11_SDK_VERSION, &d3dDevice, nullptr, &d3dContext);
        }
        if (FAILED(hr) || !d3dDevice) {
            reset();
            return false;
        }
        if (FAILED(d3dDevice->QueryInterface(__uuidof(IDXGIDevice1), (void**)&dxgiDevice)) || !dxgiDevice) {
            reset();
            return false;
        }
        dxgiDevice->SetMaximumFrameLatency(1);
        IDXGIAdapter* adapter = nullptr;
        if (FAILED(dxgiDevice->GetAdapter(&adapter)) || !adapter) {
            reset();
            return false;
        }
        hr = adapter->GetParent(__uuidof(IDXGIFactory2), (void**)&dxgiFactory);
        adapter->Release();
        if (FAILED(hr) || !dxgiFactory) {
            reset();
            return false;
        }
        if (FAILED(d2dFactory->CreateDevice(dxgiDevice, &d2dDevice)) || !d2dDevice) {
            reset();
            return false;
        }
        // DirectComposition enables per-pixel alpha compositing with DWM Acrylic/Mica backdrops.
        // Optional: if unavailable, swap chains fall back to CreateSwapChainForHwnd.
        (void)DCompositionCreateDevice(dxgiDevice, __uuidof(IDCompositionDevice), (void**)&dcompDevice);
        return true;
    }
};

struct HwndSurface {
    HWND hwnd = nullptr;
    IDXGISwapChain1* swapChain = nullptr;
    IDCompositionTarget* dcompTarget = nullptr;
    IDCompositionVisual* dcompVisual = nullptr;
    ID2D1DeviceContext* dc = nullptr;
    // One bitmap per physical buffer of the chain. In the flip model the buffers rotate at every Present, so the
    // target of the context has to point at the buffer to draw in now; keeping one bound forever draws each frame
    // into the buffer that is on the screen, and the window flickers between the new frame and the last one.
    ID2D1Bitmap1* bufferTargets[2] = {nullptr, nullptr};
    IDXGISurface* bufferSurfaces[2] = {nullptr, nullptr};
    UINT width = 0;
    UINT height = 0;
    bool inDraw = false;
    bool pendingResize = false;
    UINT pendingWidth = 0;
    UINT pendingHeight = 0;

    void dropTargets() {
        if (dc) dc->SetTarget(nullptr);
        for (int i = 0; i < 2; i++) {
            if (bufferTargets[i]) { bufferTargets[i]->Release(); bufferTargets[i] = nullptr; }
            if (bufferSurfaces[i]) { bufferSurfaces[i]->Release(); bufferSurfaces[i] = nullptr; }
        }
    }

    bool bindBackBuffer() {
        if (!swapChain || !dc) return false;
        IDXGISurface* surface = nullptr;
        HRESULT hr = swapChain->GetBuffer(0, __uuidof(IDXGISurface), (void**)&surface);
        if (FAILED(hr) || !surface) return false;
        for (int i = 0; i < 2; i++) {
            if (bufferTargets[i] && bufferSurfaces[i] == surface) {
                dc->SetTarget(bufferTargets[i]);
                surface->Release();
                return true;
            }
        }
        int slot = bufferTargets[0] == nullptr ? 0 : 1;
        D2D1_BITMAP_PROPERTIES1 props = D2D1::BitmapProperties1(
            D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
            96.0f, 96.0f
        );
        hr = dc->CreateBitmapFromDxgiSurface(surface, &props, &bufferTargets[slot]);
        if (FAILED(hr) || !bufferTargets[slot]) {
            surface->Release();
            return false;
        }
        bufferSurfaces[slot] = surface; // keeps the reference of the chain, one per buffer
        dc->SetTarget(bufferTargets[slot]);
        dc->SetDpi(96.0f, 96.0f);
        return true;
    }

    HRESULT applyResize(UINT w, UINT h) {
        if (width == w && height == h && bufferTargets[0]) return S_OK;
        dropTargets();
        HRESULT hr = swapChain->ResizeBuffers(0, w, h, DXGI_FORMAT_UNKNOWN, 0);
        if (FAILED(hr)) return hr;
        width = w;
        height = h;
        return bindBackBuffer() ? S_OK : E_FAIL;
    }

    ~HwndSurface() {
        if (dc) dc->SetTarget(nullptr);
        for (int i = 0; i < 2; i++) {
            if (bufferTargets[i]) { bufferTargets[i]->Release(); bufferTargets[i] = nullptr; }
            if (bufferSurfaces[i]) { bufferSurfaces[i]->Release(); bufferSurfaces[i] = nullptr; }
        }
        if (dc) { dc->Release(); dc = nullptr; }
        if (dcompVisual) { dcompVisual->Release(); dcompVisual = nullptr; }
        if (dcompTarget) {
            dcompTarget->SetRoot(nullptr);
            dcompTarget->Release();
            dcompTarget = nullptr;
        }
        if (swapChain) { swapChain->Release(); swapChain = nullptr; }
    }
};

struct WicOffscreenSurface {
    IWICBitmap* bitmap = nullptr;
    ID2D1RenderTarget* rt = nullptr;
    UINT width = 0;
    UINT height = 0;

    ~WicOffscreenSurface() {
        if (rt) { rt->Release(); rt = nullptr; }
        if (bitmap) { bitmap->Release(); bitmap = nullptr; }
    }
};

std::mutex g_mutex;
SharedD2DDevice g_shared;
std::unordered_map<void*, HwndSurface*> g_surfaces;
std::unordered_map<void*, WicOffscreenSurface*> g_wicSurfaces;

} // namespace

D2DRenderTargetRef D2DRenderTargetCreateHwnd(D2DFactoryRef factoryRef, void* hwnd, D2DSize size) {
    (void)factoryRef;
    if (!hwnd) return NULL;
    std::lock_guard<std::mutex> lock(g_mutex);
    if (!g_shared.ensure()) return NULL;

    UINT w = size.width >= 1.0 ? (UINT)size.width : 1u;
    UINT h = size.height >= 1.0 ? (UINT)size.height : 1u;

    HwndSurface* surface = new HwndSurface();
    surface->hwnd = (HWND)hwnd;
    surface->width = w;
    surface->height = h;

    DXGI_SWAP_CHAIN_DESC1 desc = {};
    desc.Width = w;
    desc.Height = h;
    desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    desc.Stereo = FALSE;
    desc.SampleDesc.Count = 1;
    desc.SampleDesc.Quality = 0;
    desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    desc.BufferCount = 2;
    desc.Scaling = DXGI_SCALING_STRETCH;
    desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
    desc.AlphaMode = DXGI_ALPHA_MODE_PREMULTIPLIED;

    HRESULT hr = E_FAIL;
    if (g_shared.dcompDevice) {
        hr = g_shared.dxgiFactory->CreateSwapChainForComposition(g_shared.d3dDevice, &desc, nullptr, &surface->swapChain);
        if (SUCCEEDED(hr) && surface->swapChain) {
            HRESULT hrT = g_shared.dcompDevice->CreateTargetForHwnd((HWND)hwnd, TRUE, &surface->dcompTarget);
            HRESULT hrV = SUCCEEDED(hrT) ? g_shared.dcompDevice->CreateVisual(&surface->dcompVisual) : hrT;
            if (SUCCEEDED(hrV) && surface->dcompTarget && surface->dcompVisual) {
                surface->dcompVisual->SetContent(surface->swapChain);
                surface->dcompTarget->SetRoot(surface->dcompVisual);
                g_shared.dcompDevice->Commit();
            } else {
                if (surface->dcompVisual) { surface->dcompVisual->Release(); surface->dcompVisual = nullptr; }
                if (surface->dcompTarget) { surface->dcompTarget->Release(); surface->dcompTarget = nullptr; }
                surface->swapChain->Release();
                surface->swapChain = nullptr;
                hr = E_FAIL;
            }
        }
    }
    if (FAILED(hr) || !surface->swapChain) {
        desc.Scaling = DXGI_SCALING_NONE;
        desc.AlphaMode = DXGI_ALPHA_MODE_IGNORE;
        hr = g_shared.dxgiFactory->CreateSwapChainForHwnd(g_shared.d3dDevice, (HWND)hwnd, &desc, nullptr, nullptr, &surface->swapChain);
    }
    if (FAILED(hr) || !surface->swapChain) {
        desc.Scaling = DXGI_SCALING_STRETCH;
        hr = g_shared.dxgiFactory->CreateSwapChainForHwnd(g_shared.d3dDevice, (HWND)hwnd, &desc, nullptr, nullptr, &surface->swapChain);
    }
    if (FAILED(hr) || !surface->swapChain) {
        desc.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
        hr = g_shared.dxgiFactory->CreateSwapChainForHwnd(g_shared.d3dDevice, (HWND)hwnd, &desc, nullptr, nullptr, &surface->swapChain);
    }
    if (FAILED(hr) || !surface->swapChain) {
        delete surface;
        return NULL;
    }
    g_shared.dxgiFactory->MakeWindowAssociation((HWND)hwnd, DXGI_MWA_NO_ALT_ENTER);

    hr = g_shared.d2dDevice->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &surface->dc);
    if (FAILED(hr) || !surface->dc || !surface->bindBackBuffer()) {
        delete surface;
        return NULL;
    }

    g_surfaces[(void*)surface->dc] = surface;
    return (D2DRenderTargetRef)surface->dc;
}

void D2DRenderTargetRelease(D2DRenderTargetRef target) {
    if (!target) return;
    HwndSurface* owned = nullptr;
    WicOffscreenSurface* wicOwned = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        auto it = g_surfaces.find(target);
        if (it != g_surfaces.end()) {
            owned = it->second;
            g_surfaces.erase(it);
        } else {
            auto wit = g_wicSurfaces.find(target);
            if (wit != g_wicSurfaces.end()) {
                wicOwned = wit->second;
                g_wicSurfaces.erase(wit);
            }
        }
    }
    if (owned) {
        bool hadDcomp = owned->dcompTarget != nullptr;
        delete owned;
        if (hadDcomp) {
            std::lock_guard<std::mutex> lock(g_mutex);
            if (g_shared.dcompDevice) g_shared.dcompDevice->Commit();
        }
        return;
    }
    if (wicOwned) {
        delete wicOwned;
        return;
    }
    ((ID2D1RenderTarget*)target)->Release();
}

void D2DRenderTargetBeginDraw(D2DRenderTargetRef target) {
    if (!target) return;
    HwndSurface* s = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        auto it = g_surfaces.find(target);
        if (it != g_surfaces.end()) {
            s = it->second;
            s->inDraw = true;
        }
    }
    // The last Present rotated the buffers of the chain: the context draws in the buffer that is behind now.
    if (s) s->bindBackBuffer();
    ((ID2D1RenderTarget*)target)->BeginDraw();
}

int32_t D2DRenderTargetEndDraw(D2DRenderTargetRef target) {
    if (!target) return -1;
    HRESULT hr = ((ID2D1RenderTarget*)target)->EndDraw();
    HwndSurface* s = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        auto it = g_surfaces.find(target);
        if (it != g_surfaces.end()) {
            s = it->second;
            s->inDraw = false;
        }
    }
    if (s) {
        if (SUCCEEDED(hr)) {
            // Sincroniza con la cadencia del escritorio: presentar sin sincronía en una cadena de composición
            // asoma fotogramas viejos entre los nuevos, y la ventana parpadea.
            HRESULT phr = s->swapChain->Present(1, 0);
            if (s->pendingResize) {
                s->pendingResize = false;
                (void)s->applyResize(s->pendingWidth, s->pendingHeight);
            }
            if (phr == DXGI_STATUS_OCCLUDED) return 0;
            if (phr == DXGI_ERROR_DEVICE_REMOVED || phr == DXGI_ERROR_DEVICE_RESET) {
                std::lock_guard<std::mutex> lock(g_mutex);
                g_shared.reset();
                return (int32_t)phr;
            }
            return SUCCEEDED(phr) ? 0 : (int32_t)phr;
        }
        if (s->pendingResize) {
            s->pendingResize = false;
            (void)s->applyResize(s->pendingWidth, s->pendingHeight);
        }
        if (hr == D2DERR_RECREATE_TARGET) {
            std::lock_guard<std::mutex> lock(g_mutex);
            g_shared.reset();
        }
    }
    return (int32_t)hr;
}

int32_t D2DRenderTargetResize(D2DRenderTargetRef target, D2DSize size) {
    if (!target) return -1;
    UINT w = size.width >= 1.0 ? (UINT)size.width : 1u;
    UINT h = size.height >= 1.0 ? (UINT)size.height : 1u;
    HwndSurface* s = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        auto it = g_surfaces.find(target);
        if (it != g_surfaces.end()) s = it->second;
    }
    if (s) {
        if (s->inDraw) {
            s->pendingResize = true;
            s->pendingWidth = w;
            s->pendingHeight = h;
            return 0;
        }
        HRESULT hr = s->applyResize(w, h);
        if (hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET) {
            std::lock_guard<std::mutex> lock(g_mutex);
            g_shared.reset();
        }
        return (int32_t)hr;
    }
    D2D1_SIZE_U sz = D2D1::SizeU(w, h);
    HRESULT hr = ((ID2D1HwndRenderTarget*)target)->Resize(sz);
    return (int32_t)hr;
}

void D2DRenderTargetClear(D2DRenderTargetRef target, D2DColor color) {
    if (target) {
        ((ID2D1RenderTarget*)target)->Clear(ToD2D1Color(color));
    }
}

void D2DRenderTargetFillRectangle(D2DRenderTargetRef target, D2DRect rect, D2DColor color) {
    if (!target) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->FillRectangle(ToD2D1Rect(rect), brush);
        brush->Release();
    }
}

void D2DRenderTargetDrawRectangle(D2DRenderTargetRef target, D2DRect rect, D2DColor color, double strokeWidth) {
    if (!target) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->DrawRectangle(ToD2D1Rect(rect), brush, (FLOAT)strokeWidth);
        brush->Release();
    }
}

void D2DRenderTargetFillRoundedRectangle(D2DRenderTargetRef target, D2DRoundedRect roundedRect, D2DColor color) {
    if (!target) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->FillRoundedRectangle(ToD2D1RoundedRect(roundedRect), brush);
        brush->Release();
    }
}

void D2DRenderTargetDrawRoundedRectangle(D2DRenderTargetRef target, D2DRoundedRect roundedRect, D2DColor color, double strokeWidth) {
    if (!target) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->DrawRoundedRectangle(ToD2D1RoundedRect(roundedRect), brush, (FLOAT)strokeWidth);
        brush->Release();
    }
}

void D2DRenderTargetFillEllipse(D2DRenderTargetRef target, D2DEllipse ellipse, D2DColor color) {
    if (!target) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->FillEllipse(ToD2D1Ellipse(ellipse), brush);
        brush->Release();
    }
}

void D2DRenderTargetDrawEllipse(D2DRenderTargetRef target, D2DEllipse ellipse, D2DColor color, double strokeWidth) {
    if (!target) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->DrawEllipse(ToD2D1Ellipse(ellipse), brush, (FLOAT)strokeWidth);
        brush->Release();
    }
}

void D2DRenderTargetFillGeometry(D2DRenderTargetRef target, D2DGeometryRef geometry, D2DColor color) {
    if (!target || !geometry) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->FillGeometry((ID2D1Geometry*)geometry, brush);
        brush->Release();
    }
}

void D2DRenderTargetDrawGeometry(D2DRenderTargetRef target, D2DGeometryRef geometry, D2DColor color, double strokeWidth) {
    if (!target || !geometry) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->DrawGeometry((ID2D1Geometry*)geometry, brush, (FLOAT)strokeWidth);
        brush->Release();
    }
}

void D2DRenderTargetDrawText(
    D2DRenderTargetRef target,
    const wchar_t* text,
    uint32_t textLength,
    const wchar_t* fontName,
    float fontSize,
    D2DRect layoutRect,
    D2DColor color
) {
    if (!target || !text || textLength == 0) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;

    static IDWriteFactory* dwriteFactory = NULL;
    if (!dwriteFactory) {
        HRESULT hrFact = DWriteCreateFactory(
            DWRITE_FACTORY_TYPE_SHARED,
            __uuidof(IDWriteFactory),
            reinterpret_cast<IUnknown**>(&dwriteFactory)
        );
        if (FAILED(hrFact) || !dwriteFactory) return;
    }

    const wchar_t* effectiveFont = (fontName && fontName[0] != L'\0') ? fontName : L"Segoe UI Variable";
    IDWriteTextFormat* textFormat = NULL;
    HRESULT hrFmt = dwriteFactory->CreateTextFormat(
        effectiveFont,
        NULL,
        DWRITE_FONT_WEIGHT_REGULAR,
        DWRITE_FONT_STYLE_NORMAL,
        DWRITE_FONT_STRETCH_NORMAL,
        fontSize,
        L"en-us",
        &textFormat
    );
    if (FAILED(hrFmt) || !textFormat) return;

    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hrBrush = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hrBrush) && brush) {
        D2D1_RECT_F d2dRect = ToD2D1Rect(layoutRect);
        rt->DrawText(
            text,
            textLength,
            textFormat,
            &d2dRect,
            brush
        );
        brush->Release();
    }
    textFormat->Release();
}

void D2DRenderTargetPushAxisAlignedClip(D2DRenderTargetRef target, D2DRect clipRect) {
    if (!target) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    rt->PushAxisAlignedClip(ToD2D1Rect(clipRect), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
}

void D2DRenderTargetPopAxisAlignedClip(D2DRenderTargetRef target) {
    if (!target) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    rt->PopAxisAlignedClip();
}

void* D2DRenderTargetPushTranslation(D2DRenderTargetRef target, double dx, double dy) {
    if (!target) return nullptr;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    // No state block, no reference to give back: the matrix that was in effect is kept, and put back on the pop.
    auto* saved = (D2D1_MATRIX_3X2_F*)malloc(sizeof(D2D1_MATRIX_3X2_F));
    if (!saved) return nullptr;
    rt->GetTransform(saved);
    rt->SetTransform(D2D1::Matrix3x2F::Translation((FLOAT)dx, (FLOAT)dy) * *saved);
    return saved;
}

void D2DRenderTargetPopTranslation(D2DRenderTargetRef target, void* savedState) {
    if (!target || !savedState) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    rt->SetTransform(*(D2D1_MATRIX_3X2_F*)savedState);
    free(savedState);
}

void* D2DRenderTargetPushOpacity(D2DRenderTargetRef target, double opacity) {
    if (!target) return nullptr;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    ID2D1Layer* layer = nullptr;
    if (FAILED(rt->CreateLayer(nullptr, &layer)) || !layer) return nullptr;
    // Without bounds, the group is all that is drawn until it is popped.
    D2D1_LAYER_PARAMETERS parameters = D2D1::LayerParameters(
        D2D1::InfiniteRect(), nullptr, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE, D2D1::Matrix3x2F::Identity(),
        (FLOAT)opacity, nullptr, D2D1_LAYER_OPTIONS_NONE);
    rt->PushLayer(&parameters, layer);
    return layer;
}

void D2DRenderTargetPopOpacity(D2DRenderTargetRef target, void* layerRef) {
    if (!target || !layerRef) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;
    rt->PopLayer();
    ((ID2D1Layer*)layerRef)->Release();
}

void D2DRenderTargetFillLinearGradient(
    D2DRenderTargetRef target,
    D2DRect rect,
    D2DPoint startPoint,
    D2DPoint endPoint,
    D2DColor startColor,
    D2DColor endColor
) {
    if (!target) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;

    D2D1_GRADIENT_STOP gradientStops[2];
    gradientStops[0].color = ToD2D1Color(startColor);
    gradientStops[0].position = 0.0f;
    gradientStops[1].color = ToD2D1Color(endColor);
    gradientStops[1].position = 1.0f;

    ID2D1GradientStopCollection* pGradientStops = NULL;
    HRESULT hr = rt->CreateGradientStopCollection(
        gradientStops,
        2,
        D2D1_GAMMA_2_2,
        D2D1_EXTEND_MODE_CLAMP,
        &pGradientStops
    );

    if (SUCCEEDED(hr) && pGradientStops) {
        ID2D1LinearGradientBrush* pLinearGradientBrush = NULL;
        D2D1_LINEAR_GRADIENT_BRUSH_PROPERTIES properties;
        properties.startPoint = ToD2D1Point(startPoint);
        properties.endPoint = ToD2D1Point(endPoint);

        hr = rt->CreateLinearGradientBrush(
            properties,
            pGradientStops,
            &pLinearGradientBrush
        );

        if (SUCCEEDED(hr) && pLinearGradientBrush) {
            rt->FillRectangle(ToD2D1Rect(rect), pLinearGradientBrush);
            pLinearGradientBrush->Release();
        }
        pGradientStops->Release();
    }
}

static IDWriteFactory* D2DGetSharedDWriteFactory() {
    static IDWriteFactory* dwriteFactory = NULL;
    if (!dwriteFactory) {
        HRESULT hr = DWriteCreateFactory(
            DWRITE_FACTORY_TYPE_SHARED,
            __uuidof(IDWriteFactory),
            reinterpret_cast<IUnknown**>(&dwriteFactory)
        );
        if (FAILED(hr)) {
            dwriteFactory = NULL;
        }
    }
    return dwriteFactory;
}

void D2DFontFaceRetain(void* fontFace) {
    if (fontFace) {
        ((IDWriteFontFace*)fontFace)->AddRef();
    }
}

void D2DFontFaceRelease(void* fontFace) {
    if (fontFace) {
        ((IDWriteFontFace*)fontFace)->Release();
    }
}

void* D2DFontFaceCreateByName(const wchar_t* familyName) {
    if (!familyName || familyName[0] == L'\0') return NULL;
    IDWriteFactory* dwriteFactory = D2DGetSharedDWriteFactory();
    if (!dwriteFactory) return NULL;

    IDWriteFontCollection* collection = NULL;
    if (FAILED(dwriteFactory->GetSystemFontCollection(&collection, FALSE)) || !collection) {
        return NULL;
    }

    UINT32 index = 0;
    BOOL exists = FALSE;
    HRESULT hr = collection->FindFamilyName(familyName, &index, &exists);
    if (FAILED(hr) || !exists) {
        collection->Release();
        return NULL;
    }

    IDWriteFontFamily* family = NULL;
    hr = collection->GetFontFamily(index, &family);
    collection->Release();
    if (FAILED(hr) || !family) return NULL;

    IDWriteFont* font = NULL;
    hr = family->GetFirstMatchingFont(DWRITE_FONT_WEIGHT_REGULAR, DWRITE_FONT_STRETCH_NORMAL, DWRITE_FONT_STYLE_NORMAL, &font);
    family->Release();
    if (FAILED(hr) || !font) return NULL;

    IDWriteFontFace* face = NULL;
    hr = font->CreateFontFace(&face);
    font->Release();
    if (FAILED(hr) || !face) return NULL;
    return (void*)face;
}

uint16_t D2DFontFaceGetGlyphIndex(void* fontFace, uint32_t codePoint) {
    if (!fontFace) return 0;
    UINT32 cp = codePoint;
    UINT16 glyphIndex = 0;
    HRESULT hr = ((IDWriteFontFace*)fontFace)->GetGlyphIndices(&cp, 1, &glyphIndex);
    return SUCCEEDED(hr) ? glyphIndex : 0;
}

void D2DRenderTargetSetAntialiasMode(D2DRenderTargetRef target, bool antialiased) {
    if (!target) return;
    ((ID2D1RenderTarget*)target)->SetAntialiasMode(
        antialiased ? D2D1_ANTIALIAS_MODE_PER_PRIMITIVE : D2D1_ANTIALIAS_MODE_ALIASED
    );
}

void D2DRenderTargetSetTextAntialiasMode(D2DRenderTargetRef target, int32_t mode) {
    if (!target) return;
    D2D1_TEXT_ANTIALIAS_MODE d2dMode = D2D1_TEXT_ANTIALIAS_MODE_DEFAULT;
    if (mode == 0) {
        d2dMode = D2D1_TEXT_ANTIALIAS_MODE_ALIASED;
    } else if (mode == 1) {
        d2dMode = D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE;
    } else {
        d2dMode = D2D1_TEXT_ANTIALIAS_MODE_DEFAULT;
    }
    ((ID2D1RenderTarget*)target)->SetTextAntialiasMode(d2dMode);
}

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
) {
    if (!target || !fontFace || !glyphs || !positions || count == 0 || !matrix6 || fontSize <= 0.0f) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;

    ID2D1SolidColorBrush* brush = NULL;
    if (FAILED(rt->CreateSolidColorBrush(ToD2D1Color(color), &brush)) || !brush) return;

    std::vector<FLOAT> advances(count, 0.0f);
    std::vector<DWRITE_GLYPH_OFFSET> offsets(count);
    for (uint32_t i = 0; i < count; i++) {
        offsets[i].advanceOffset = (FLOAT)positions[i].x;
        offsets[i].ascenderOffset = (FLOAT)positions[i].y;
    }

    DWRITE_GLYPH_RUN glyphRun = {};
    glyphRun.fontFace = (IDWriteFontFace*)fontFace;
    glyphRun.fontEmSize = fontSize;
    glyphRun.glyphCount = count;
    glyphRun.glyphIndices = glyphs;
    glyphRun.glyphAdvances = advances.data();
    glyphRun.glyphOffsets = offsets.data();
    glyphRun.isSideways = FALSE;
    glyphRun.bidiLevel = 0;

    DWRITE_MEASURING_MODE dwriteMode = DWRITE_MEASURING_MODE_NATURAL;
    if (measuringMode == 1) {
        dwriteMode = DWRITE_MEASURING_MODE_GDI_CLASSIC;
    } else if (measuringMode == 2) {
        dwriteMode = DWRITE_MEASURING_MODE_GDI_NATURAL;
    }

    // CoreText glyph space has +Y upward; Direct2D DrawGlyphRun draws ascenders in -Y.
    // Pre-multiplying by S(1, -1) flips D2D local space into CoreText Y-up before applying
    // matrix6 (textMatrix * ctm) and the render target's existing transform.
    D2D1_MATRIX_3X2_F saved;
    rt->GetTransform(&saved);

    D2D1_MATRIX_3X2_F combined = D2D1::Matrix3x2F(
        (FLOAT)matrix6[0],  (FLOAT)matrix6[1],
        (FLOAT)-matrix6[2], (FLOAT)-matrix6[3],
        (FLOAT)matrix6[4],  (FLOAT)matrix6[5]
    );
    rt->SetTransform(combined * saved);
    rt->DrawGlyphRun(D2D1::Point2F(0.0f, 0.0f), &glyphRun, brush, dwriteMode);
    rt->SetTransform(saved);

    brush->Release();
}

void D2DRenderTargetDrawGlyphRun(
    D2DRenderTargetRef target,
    void* fontFace,
    float fontSize,
    const uint16_t* glyphs,
    const D2DPoint* positions,
    uint32_t count,
    const double* matrix6,
    D2DColor color
) {
    D2DRenderTargetDrawGlyphRunWithMode(target, fontFace, fontSize, glyphs, positions, count, matrix6, color, 0);
}

void D2DRenderTargetDrawBitmap(
    D2DRenderTargetRef target,
    const uint8_t* rgbaStraight,
    uint32_t pixelWidth,
    uint32_t pixelHeight,
    D2DRect destRect,
    const double* matrix6,
    double opacity,
    bool nearestNeighbor
) {
    if (!target || !rgbaStraight || pixelWidth == 0 || pixelHeight == 0 || !matrix6) return;
    ID2D1RenderTarget* rt = (ID2D1RenderTarget*)target;

    const size_t pixelCount = (size_t)pixelWidth * (size_t)pixelHeight;
    std::vector<uint8_t> bgra(pixelCount * 4);
    for (size_t i = 0; i < pixelCount; i++) {
        const size_t o = i * 4;
        const uint32_t r = rgbaStraight[o];
        const uint32_t g = rgbaStraight[o + 1];
        const uint32_t b = rgbaStraight[o + 2];
        const uint32_t a = rgbaStraight[o + 3];
        if (a == 255) {
            bgra[o]     = (uint8_t)b;
            bgra[o + 1] = (uint8_t)g;
            bgra[o + 2] = (uint8_t)r;
            bgra[o + 3] = 255;
        } else if (a == 0) {
            bgra[o] = bgra[o + 1] = bgra[o + 2] = bgra[o + 3] = 0;
        } else {
            bgra[o]     = (uint8_t)((b * a + 127) / 255);
            bgra[o + 1] = (uint8_t)((g * a + 127) / 255);
            bgra[o + 2] = (uint8_t)((r * a + 127) / 255);
            bgra[o + 3] = (uint8_t)a;
        }
    }

    D2D1_BITMAP_PROPERTIES props = D2D1::BitmapProperties(
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        96.0f,
        96.0f
    );
    ID2D1Bitmap* bitmap = NULL;
    HRESULT hr = rt->CreateBitmap(
        D2D1::SizeU(pixelWidth, pixelHeight),
        bgra.data(),
        pixelWidth * 4,
        &props,
        &bitmap
    );
    if (FAILED(hr) || !bitmap) return;

    D2D1_MATRIX_3X2_F saved;
    rt->GetTransform(&saved);
    D2D1_MATRIX_3X2_F mat = D2D1::Matrix3x2F(
        (FLOAT)matrix6[0], (FLOAT)matrix6[1],
        (FLOAT)matrix6[2], (FLOAT)matrix6[3],
        (FLOAT)matrix6[4], (FLOAT)matrix6[5]
    );
    rt->SetTransform(mat * saved);
    rt->DrawBitmap(
        bitmap,
        ToD2D1Rect(destRect),
        (FLOAT)opacity,
        nearestNeighbor ? D2D1_BITMAP_INTERPOLATION_MODE_NEAREST_NEIGHBOR : D2D1_BITMAP_INTERPOLATION_MODE_LINEAR
    );
    rt->SetTransform(saved);
    bitmap->Release();
}

D2DRenderTargetRef D2DRenderTargetCreateWicOffscreen(int32_t width, int32_t height) {
    if (width <= 0 || height <= 0) return NULL;
    ID2D1Factory1* d2dFactory = D2DGetSharedFactory();
    if (!d2dFactory) return NULL;

    (void)CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    IWICImagingFactory* wicFactory = NULL;
    HRESULT hr = CoCreateInstance(
        CLSID_WICImagingFactory,
        NULL,
        CLSCTX_INPROC_SERVER,
        IID_PPV_ARGS(&wicFactory)
    );
    if (FAILED(hr) || !wicFactory) return NULL;

    IWICBitmap* wicBitmap = NULL;
    hr = wicFactory->CreateBitmap(
        (UINT)width,
        (UINT)height,
        GUID_WICPixelFormat32bppPBGRA,
        WICBitmapCacheOnLoad,
        &wicBitmap
    );
    wicFactory->Release();
    if (FAILED(hr) || !wicBitmap) return NULL;

    D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED),
        96.0f,
        96.0f
    );
    ID2D1RenderTarget* rt = NULL;
    hr = d2dFactory->CreateWicBitmapRenderTarget(wicBitmap, props, &rt);
    if (FAILED(hr) || !rt) {
        wicBitmap->Release();
        return NULL;
    }

    auto* surface = new WicOffscreenSurface();
    surface->bitmap = wicBitmap;
    surface->rt = rt;
    surface->width = (UINT)width;
    surface->height = (UINT)height;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        g_wicSurfaces[(void*)rt] = surface;
    }
    return (D2DRenderTargetRef)rt;
}

bool D2DRenderTargetReadWicPixels(D2DRenderTargetRef target, uint8_t* outBGRA, uint32_t rowBytes) {
    if (!target || !outBGRA) return false;
    IWICBitmap* bitmap = nullptr;
    UINT w = 0, h = 0;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        auto it = g_wicSurfaces.find(target);
        if (it == g_wicSurfaces.end() || !it->second || !it->second->bitmap) return false;
        bitmap = it->second->bitmap;
        w = it->second->width;
        h = it->second->height;
        bitmap->AddRef();
    }
    WICRect rect = { 0, 0, (INT)w, (INT)h };
    HRESULT hr = bitmap->CopyPixels(&rect, rowBytes, rowBytes * h, outBGRA);
    bitmap->Release();
    return SUCCEEDED(hr);
}

#else

D2DRenderTargetRef D2DRenderTargetCreateHwnd(D2DFactoryRef factory, void* hwnd, D2DSize size) {
    StubD2DRenderTarget* stub = (StubD2DRenderTarget*)malloc(sizeof(StubD2DRenderTarget));
    if (stub) {
        stub->refCount = 1;
        stub->size = size;
        stub->isDrawing = false;
        stub->commandCount = 0;
    }
    return (D2DRenderTargetRef)stub;
}

void D2DRenderTargetRelease(D2DRenderTargetRef target) {
    if (target) {
        free(target);
    }
}

void D2DRenderTargetBeginDraw(D2DRenderTargetRef target) {
    if (target) {
        ((StubD2DRenderTarget*)target)->isDrawing = true;
        ((StubD2DRenderTarget*)target)->commandCount = 0;
    }
}

int32_t D2DRenderTargetEndDraw(D2DRenderTargetRef target) {
    if (!target) return -1;
    ((StubD2DRenderTarget*)target)->isDrawing = false;
    return 0;
}

int32_t D2DRenderTargetResize(D2DRenderTargetRef target, D2DSize size) {
    if (!target) return -1;
    ((StubD2DRenderTarget*)target)->size = size;
    return 0;
}

void D2DRenderTargetClear(D2DRenderTargetRef target, D2DColor color) {
    if (target) {
        ((StubD2DRenderTarget*)target)->lastClearColor = color;
    }
}

void D2DRenderTargetFillRectangle(D2DRenderTargetRef target, D2DRect rect, D2DColor color) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DRenderTargetDrawRectangle(D2DRenderTargetRef target, D2DRect rect, D2DColor color, double strokeWidth) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DRenderTargetFillRoundedRectangle(D2DRenderTargetRef target, D2DRoundedRect roundedRect, D2DColor color) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DRenderTargetDrawRoundedRectangle(D2DRenderTargetRef target, D2DRoundedRect roundedRect, D2DColor color, double strokeWidth) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DRenderTargetFillEllipse(D2DRenderTargetRef target, D2DEllipse ellipse, D2DColor color) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DRenderTargetDrawEllipse(D2DRenderTargetRef target, D2DEllipse ellipse, D2DColor color, double strokeWidth) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DRenderTargetFillGeometry(D2DRenderTargetRef target, D2DGeometryRef geometry, D2DColor color) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DRenderTargetDrawGeometry(D2DRenderTargetRef target, D2DGeometryRef geometry, D2DColor color, double strokeWidth) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DRenderTargetDrawText(
    D2DRenderTargetRef target,
    const wchar_t* text,
    uint32_t textLength,
    const wchar_t* fontName,
    float fontSize,
    D2DRect layoutRect,
    D2DColor color
) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DRenderTargetPushAxisAlignedClip(D2DRenderTargetRef target, D2DRect clipRect) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DRenderTargetPopAxisAlignedClip(D2DRenderTargetRef target) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void* D2DRenderTargetPushTranslation(D2DRenderTargetRef target, double dx, double dy) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
    return nullptr;
}

void D2DRenderTargetPopTranslation(D2DRenderTargetRef target, void* savedState) {
    (void)savedState;
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void* D2DRenderTargetPushOpacity(D2DRenderTargetRef target, double opacity) {
    (void)opacity;
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
    return nullptr;
}

void D2DRenderTargetPopOpacity(D2DRenderTargetRef target, void* layerRef) {
    (void)layerRef;
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DRenderTargetFillLinearGradient(
    D2DRenderTargetRef target,
    D2DRect rect,
    D2DPoint startPoint,
    D2DPoint endPoint,
    D2DColor startColor,
    D2DColor endColor
) {
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}

void D2DFontFaceRetain(void* fontFace) { (void)fontFace; }
void D2DFontFaceRelease(void* fontFace) { (void)fontFace; }
void* D2DFontFaceCreateByName(const wchar_t* familyName) { (void)familyName; return NULL; }
uint16_t D2DFontFaceGetGlyphIndex(void* fontFace, uint32_t codePoint) { (void)fontFace; (void)codePoint; return 0; }
void D2DRenderTargetSetAntialiasMode(D2DRenderTargetRef target, bool antialiased) {
    (void)antialiased;
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}
void D2DRenderTargetSetTextAntialiasMode(D2DRenderTargetRef target, int32_t mode) {
    (void)mode;
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}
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
) {
    (void)fontFace; (void)fontSize; (void)glyphs; (void)positions; (void)count; (void)matrix6; (void)color; (void)measuringMode;
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}
void D2DRenderTargetDrawGlyphRun(
    D2DRenderTargetRef target,
    void* fontFace,
    float fontSize,
    const uint16_t* glyphs,
    const D2DPoint* positions,
    uint32_t count,
    const double* matrix6,
    D2DColor color
) {
    D2DRenderTargetDrawGlyphRunWithMode(target, fontFace, fontSize, glyphs, positions, count, matrix6, color, 0);
}
void D2DRenderTargetDrawBitmap(
    D2DRenderTargetRef target,
    const uint8_t* rgbaStraight,
    uint32_t pixelWidth,
    uint32_t pixelHeight,
    D2DRect destRect,
    const double* matrix6,
    double opacity,
    bool nearestNeighbor
) {
    (void)rgbaStraight; (void)pixelWidth; (void)pixelHeight; (void)destRect;
    (void)matrix6; (void)opacity; (void)nearestNeighbor;
    if (target) {
        ((StubD2DRenderTarget*)target)->commandCount++;
    }
}
D2DRenderTargetRef D2DRenderTargetCreateWicOffscreen(int32_t width, int32_t height) {
    (void)width; (void)height;
    return NULL;
}
bool D2DRenderTargetReadWicPixels(D2DRenderTargetRef target, uint8_t* outBGRA, uint32_t rowBytes) {
    (void)target; (void)outBGRA; (void)rowBytes;
    return false;
}

#endif
