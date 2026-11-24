#include "../internal/D2DInternal.h"
#include "../include/D2DRenderTarget.h"
#include <stdlib.h>

#if defined(_WIN32)

D2DRenderTargetRef D2DRenderTargetCreateHwnd(D2DFactoryRef factoryRef, void* hwnd, D2DSize size) {
    if (!factoryRef || !hwnd) return NULL;
    ID2D1Factory* factory = (ID2D1Factory*)factoryRef;
    
    D2D1_RENDER_TARGET_PROPERTIES rtProps = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT,
        D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED)
    );
    
    D2D1_HWND_RENDER_TARGET_PROPERTIES hwndProps = D2D1::HwndRenderTargetProperties(
        (HWND)hwnd,
        D2D1::SizeU((UINT32)size.width, (UINT32)size.height),
        D2D1_PRESENT_OPTIONS_RETAIN_CONTENTS
    );
    
    ID2D1HwndRenderTarget* hwndRT = NULL;
    HRESULT hr = factory->CreateHwndRenderTarget(rtProps, hwndProps, &hwndRT);
    if (FAILED(hr) || !hwndRT) {
        return NULL;
    }
    return (D2DRenderTargetRef)hwndRT;
}

void D2DRenderTargetRelease(D2DRenderTargetRef target) {
    if (target) {
        ((ID2D1HwndRenderTarget*)target)->Release();
    }
}

void D2DRenderTargetBeginDraw(D2DRenderTargetRef target) {
    if (target) {
        ((ID2D1HwndRenderTarget*)target)->BeginDraw();
    }
}

int32_t D2DRenderTargetEndDraw(D2DRenderTargetRef target) {
    if (!target) return -1;
    HRESULT hr = ((ID2D1HwndRenderTarget*)target)->EndDraw();
    return (int32_t)hr;
}

int32_t D2DRenderTargetResize(D2DRenderTargetRef target, D2DSize size) {
    if (!target) return -1;
    D2D1_SIZE_U sz = D2D1::SizeU((UINT32)size.width, (UINT32)size.height);
    HRESULT hr = ((ID2D1HwndRenderTarget*)target)->Resize(sz);
    return (int32_t)hr;
}

void D2DRenderTargetClear(D2DRenderTargetRef target, D2DColor color) {
    if (target) {
        ((ID2D1HwndRenderTarget*)target)->Clear(ToD2D1Color(color));
    }
}

void D2DRenderTargetFillRectangle(D2DRenderTargetRef target, D2DRect rect, D2DColor color) {
    if (!target) return;
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->FillRectangle(ToD2D1Rect(rect), brush);
        brush->Release();
    }
}

void D2DRenderTargetDrawRectangle(D2DRenderTargetRef target, D2DRect rect, D2DColor color, double strokeWidth) {
    if (!target) return;
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->DrawRectangle(ToD2D1Rect(rect), brush, (FLOAT)strokeWidth);
        brush->Release();
    }
}

void D2DRenderTargetFillRoundedRectangle(D2DRenderTargetRef target, D2DRoundedRect roundedRect, D2DColor color) {
    if (!target) return;
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->FillRoundedRectangle(ToD2D1RoundedRect(roundedRect), brush);
        brush->Release();
    }
}

void D2DRenderTargetDrawRoundedRectangle(D2DRenderTargetRef target, D2DRoundedRect roundedRect, D2DColor color, double strokeWidth) {
    if (!target) return;
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->DrawRoundedRectangle(ToD2D1RoundedRect(roundedRect), brush, (FLOAT)strokeWidth);
        brush->Release();
    }
}

void D2DRenderTargetFillEllipse(D2DRenderTargetRef target, D2DEllipse ellipse, D2DColor color) {
    if (!target) return;
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->FillEllipse(ToD2D1Ellipse(ellipse), brush);
        brush->Release();
    }
}

void D2DRenderTargetDrawEllipse(D2DRenderTargetRef target, D2DEllipse ellipse, D2DColor color, double strokeWidth) {
    if (!target) return;
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->DrawEllipse(ToD2D1Ellipse(ellipse), brush, (FLOAT)strokeWidth);
        brush->Release();
    }
}

void D2DRenderTargetFillGeometry(D2DRenderTargetRef target, D2DGeometryRef geometry, D2DColor color) {
    if (!target || !geometry) return;
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (SUCCEEDED(hr) && brush) {
        rt->FillGeometry((ID2D1Geometry*)geometry, brush);
        brush->Release();
    }
}

void D2DRenderTargetDrawGeometry(D2DRenderTargetRef target, D2DGeometryRef geometry, D2DColor color, double strokeWidth) {
    if (!target || !geometry) return;
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;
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
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;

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
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;
    rt->PushAxisAlignedClip(ToD2D1Rect(clipRect), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
}

void D2DRenderTargetPopAxisAlignedClip(D2DRenderTargetRef target) {
    if (!target) return;
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;
    rt->PopAxisAlignedClip();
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
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;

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

#endif
