#ifndef D2D_INTERNAL_H
#define D2D_INTERNAL_H

#include "../include/D2DTypes.h"

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d2d1.h>
#include <d2d1_1.h>
#include <d2d1helper.h>
#include <d3d11.h>
#include <dxgi1_2.h>
#include <dcomp.h>
#include <dwrite.h>

#ifdef __cplusplus
ID2D1Factory1* D2DGetSharedFactory();

static inline D2D1_COLOR_F ToD2D1Color(D2DColor c) {
    return D2D1::ColorF((FLOAT)c.r, (FLOAT)c.g, (FLOAT)c.b, (FLOAT)c.a);
}

static inline D2D1_RECT_F ToD2D1Rect(D2DRect r) {
    return D2D1::RectF((FLOAT)r.x, (FLOAT)r.y, (FLOAT)(r.x + r.width), (FLOAT)(r.y + r.height));
}

static inline D2D1_ROUNDED_RECT ToD2D1RoundedRect(D2DRoundedRect rr) {
    D2D1_ROUNDED_RECT res;
    res.rect = ToD2D1Rect(rr.rect);
    res.radiusX = (FLOAT)rr.radiusX;
    res.radiusY = (FLOAT)rr.radiusY;
    return res;
}

static inline D2D1_ELLIPSE ToD2D1Ellipse(D2DEllipse e) {
    D2D1_ELLIPSE res;
    res.point = D2D1::Point2F((FLOAT)e.point.x, (FLOAT)e.point.y);
    res.radiusX = (FLOAT)e.radiusX;
    res.radiusY = (FLOAT)e.radiusY;
    return res;
}

static inline D2D1_POINT_2F ToD2D1Point(D2DPoint p) {
    return D2D1::Point2F((FLOAT)p.x, (FLOAT)p.y);
}
#endif /* __cplusplus */

#else
/* Non-Windows stub structures for host build compatibility */
typedef struct StubD2DFactory {
    uint32_t refCount;
} StubD2DFactory;

typedef struct StubD2DRenderTarget {
    uint32_t refCount;
    D2DSize size;
    bool isDrawing;
    uint32_t commandCount;
    D2DColor lastClearColor;
} StubD2DRenderTarget;

typedef struct StubD2DResource {
    uint32_t refCount;
    D2DColor color;
} StubD2DResource;
#endif

#endif /* D2D_INTERNAL_H */
