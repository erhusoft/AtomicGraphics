#include "../internal/D2DInternal.h"
#include "../include/D2DResources.h"
#include <stdlib.h>

#if defined(_WIN32)

D2DSolidColorBrushRef D2DCreateSolidColorBrush(D2DRenderTargetRef target, D2DColor color) {
    if (!target) return NULL;
    ID2D1HwndRenderTarget* rt = (ID2D1HwndRenderTarget*)target;
    ID2D1SolidColorBrush* brush = NULL;
    HRESULT hr = rt->CreateSolidColorBrush(ToD2D1Color(color), &brush);
    if (FAILED(hr) || !brush) {
        return NULL;
    }
    return (D2DSolidColorBrushRef)brush;
}

void D2DSolidColorBrushSetColor(D2DSolidColorBrushRef brush, D2DColor color) {
    if (brush) {
        ((ID2D1SolidColorBrush*)brush)->SetColor(ToD2D1Color(color));
    }
}

void D2DResourceRelease(void* resource) {
    if (resource) {
        ((IUnknown*)resource)->Release();
    }
}

#else

D2DSolidColorBrushRef D2DCreateSolidColorBrush(D2DRenderTargetRef target, D2DColor color) {
    StubD2DResource* res = (StubD2DResource*)malloc(sizeof(StubD2DResource));
    if (res) {
        res->refCount = 1;
        res->color = color;
    }
    return (D2DSolidColorBrushRef)res;
}

void D2DSolidColorBrushSetColor(D2DSolidColorBrushRef brush, D2DColor color) {
    if (brush) {
        ((StubD2DResource*)brush)->color = color;
    }
}

void D2DResourceRelease(void* resource) {
    if (resource) {
        free(resource);
    }
}

#endif
