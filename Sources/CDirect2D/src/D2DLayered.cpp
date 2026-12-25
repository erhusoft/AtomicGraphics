#include "../internal/D2DInternal.h"
#include "../include/D2DLayered.h"

#if defined(_WIN32)

namespace {
struct LayeredTarget {
    ID2D1Factory *factory = nullptr;
    ID2D1DCRenderTarget *target = nullptr;
    HWND hwnd = nullptr;
    HDC dc = nullptr;
    HBITMAP bitmap = nullptr;
    HGDIOBJ old = nullptr;
    UINT32 width = 0, height = 0;

    /// A bitmap of the size, with alpha and see-through.
    bool makeBitmap(UINT32 w, UINT32 h) {
        if (bitmap) {
            SelectObject(dc, old);
            DeleteObject(bitmap);
            bitmap = nullptr;
        }
        width = w ? w : 1;
        height = h ? h : 1;
        BITMAPINFO info = {};
        info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        info.bmiHeader.biWidth = (LONG)width;
        info.bmiHeader.biHeight = -(LONG)height;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        info.bmiHeader.biCompression = BI_RGB;
        void *bits = nullptr;
        bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
        if (!bitmap) return false;
        old = SelectObject(dc, bitmap);
        return true;
    }
};

/// The rounded rectangle and the arrow, as one shape.
ID2D1Geometry *bubble(ID2D1Factory *factory, D2DRect body, double radius, bool hasArrow, D2DPoint base1, D2DPoint tip, D2DPoint base2) {
    ID2D1RoundedRectangleGeometry *rounded = nullptr;
    D2D1_ROUNDED_RECT shape = {ToD2D1Rect(body), (FLOAT)radius, (FLOAT)radius};
    if (FAILED(factory->CreateRoundedRectangleGeometry(shape, &rounded))) return nullptr;
    if (!hasArrow) return rounded;
    ID2D1PathGeometry *arrow = nullptr, *joined = nullptr;
    ID2D1GeometrySink *sink = nullptr;
    bool made = SUCCEEDED(factory->CreatePathGeometry(&arrow)) && SUCCEEDED(arrow->Open(&sink));
    if (made) {
        sink->BeginFigure(ToD2D1Point(base1), D2D1_FIGURE_BEGIN_FILLED);
        sink->AddLine(ToD2D1Point(tip));
        sink->AddLine(ToD2D1Point(base2));
        sink->EndFigure(D2D1_FIGURE_END_CLOSED);
        made = SUCCEEDED(sink->Close());
        sink->Release();
    }
    if (made && SUCCEEDED(factory->CreatePathGeometry(&joined)) && SUCCEEDED(joined->Open(&sink))) {
        made = SUCCEEDED(rounded->CombineWithGeometry(arrow, D2D1_COMBINE_MODE_UNION, nullptr, sink)) && SUCCEEDED(sink->Close());
        sink->Release();
    } else {
        made = false;
    }
    if (arrow) arrow->Release();
    if (!made) {
        if (joined) joined->Release();
        return rounded;
    }
    rounded->Release();
    return joined;
}
}

D2DLayeredTargetRef D2DLayeredTargetCreate(D2DFactoryRef factoryRef, void *hwnd, D2DSize size) {
    if (!factoryRef || !hwnd) return NULL;
    auto *layered = new LayeredTarget();
    layered->factory = (ID2D1Factory *)factoryRef;
    layered->factory->AddRef();
    layered->hwnd = (HWND)hwnd;
    HDC screen = GetDC(nullptr);
    layered->dc = CreateCompatibleDC(screen);
    ReleaseDC(nullptr, screen);
    D2D1_RENDER_TARGET_PROPERTIES properties = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT, D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED));
    if (!layered->dc || FAILED(layered->factory->CreateDCRenderTarget(&properties, &layered->target))
        || !layered->makeBitmap((UINT32)size.width, (UINT32)size.height)) {
        D2DLayeredTargetRelease(layered);
        return NULL;
    }
    return layered;
}

void D2DLayeredTargetRelease(D2DLayeredTargetRef ref) {
    auto *layered = (LayeredTarget *)ref;
    if (!layered) return;
    if (layered->target) layered->target->Release();
    if (layered->bitmap) {
        SelectObject(layered->dc, layered->old);
        DeleteObject(layered->bitmap);
    }
    if (layered->dc) DeleteDC(layered->dc);
    if (layered->factory) layered->factory->Release();
    delete layered;
}

D2DRenderTargetRef D2DLayeredTargetRenderTarget(D2DLayeredTargetRef ref) {
    auto *layered = (LayeredTarget *)ref;
    return layered ? (D2DRenderTargetRef)(ID2D1RenderTarget *)layered->target : NULL;
}

void D2DLayeredTargetBeginDraw(D2DLayeredTargetRef ref) {
    auto *layered = (LayeredTarget *)ref;
    if (!layered) return;
    RECT area = {0, 0, (LONG)layered->width, (LONG)layered->height};
    layered->target->BindDC(layered->dc, &area);
    layered->target->BeginDraw();
}

int32_t D2DLayeredTargetEndDraw(D2DLayeredTargetRef ref) {
    auto *layered = (LayeredTarget *)ref;
    if (!layered) return -1;
    HRESULT result = layered->target->EndDraw();
    if (FAILED(result)) return (int32_t)result;
    RECT place;
    GetWindowRect(layered->hwnd, &place);
    POINT origin = {place.left, place.top}, from = {0, 0};
    SIZE size = {(LONG)layered->width, (LONG)layered->height};
    BLENDFUNCTION blend = {AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    if (!UpdateLayeredWindow(layered->hwnd, nullptr, &origin, &size, layered->dc, &from, 0, &blend, ULW_ALPHA))
        return (int32_t)HRESULT_FROM_WIN32(GetLastError());
    return 0;
}

int32_t D2DLayeredTargetResize(D2DLayeredTargetRef ref, D2DSize size) {
    auto *layered = (LayeredTarget *)ref;
    if (!layered) return -1;
    UINT32 width = (UINT32)size.width, height = (UINT32)size.height;
    if (width == layered->width && height == layered->height) return 0;
    return layered->makeBitmap(width, height) ? 0 : -1;
}

void D2DLayeredTargetFillBubble(D2DLayeredTargetRef ref, D2DRect body, double radius, bool hasArrow,
                                D2DPoint base1, D2DPoint tip, D2DPoint base2,
                                D2DColor fill, D2DColor border, double borderWidth,
                                D2DColor shadow, double shadowRadius, double shadowOffset) {
    auto *layered = (LayeredTarget *)ref;
    if (!layered) return;
    ID2D1Geometry *shape = bubble(layered->factory, body, radius, hasArrow, base1, tip, base2);
    if (!shape) return;
    ID2D1RenderTarget *target = layered->target;
    ID2D1SolidColorBrush *brush = nullptr;
    if (SUCCEEDED(target->CreateSolidColorBrush(ToD2D1Color(shadow), &brush))) {
        // A blur drawn by hand: the edge of the shape, ever wider and fainter, as the shadow of the system does.
        D2D1_MATRIX_3X2_F matrix;
        target->GetTransform(&matrix);
        target->SetTransform(D2D1::Matrix3x2F::Translation(0, (FLOAT)shadowOffset) * matrix);
        int steps = (int)(shadowRadius > 1 ? shadowRadius : 1);
        for (int step = steps; step >= 1; step--) {
            float fade = 1.0f - (float)(step - 1) / (float)steps;
            brush->SetOpacity(fade * fade / (float)steps * 2.0f);
            target->DrawGeometry(shape, brush, (FLOAT)(step * 2));
        }
        brush->SetOpacity(1);
        target->FillGeometry(shape, brush);
        target->SetTransform(matrix);
        brush->Release();
    }
    if (SUCCEEDED(target->CreateSolidColorBrush(ToD2D1Color(fill), &brush))) {
        target->FillGeometry(shape, brush);
        brush->Release();
    }
    if (borderWidth > 0 && SUCCEEDED(target->CreateSolidColorBrush(ToD2D1Color(border), &brush))) {
        target->DrawGeometry(shape, brush, (FLOAT)borderWidth);
        brush->Release();
    }
    shape->Release();
}

#endif
