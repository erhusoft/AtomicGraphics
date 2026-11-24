#include "../internal/D2DInternal.h"
#include "../include/D2DGeometry.h"
#include <stdlib.h>

#if defined(_WIN32)

D2DPathGeometryRef D2DPathGeometryCreate(D2DFactoryRef factoryRef) {
    if (!factoryRef) return NULL;
    ID2D1Factory* factory = (ID2D1Factory*)factoryRef;
    ID2D1PathGeometry* pathGeo = NULL;
    HRESULT hr = factory->CreatePathGeometry(&pathGeo);
    if (FAILED(hr) || !pathGeo) {
        return NULL;
    }
    return (D2DPathGeometryRef)pathGeo;
}

D2DGeometrySinkRef D2DPathGeometryOpen(D2DPathGeometryRef geometryRef) {
    if (!geometryRef) return NULL;
    ID2D1PathGeometry* pathGeo = (ID2D1PathGeometry*)geometryRef;
    ID2D1GeometrySink* sink = NULL;
    HRESULT hr = pathGeo->Open(&sink);
    if (FAILED(hr) || !sink) {
        return NULL;
    }
    return (D2DGeometrySinkRef)sink;
}

void D2DGeometrySinkBeginFigure(D2DGeometrySinkRef sink, D2DPoint startPoint, bool isFilled) {
    if (sink) {
        D2D1_FIGURE_BEGIN fb = isFilled ? D2D1_FIGURE_BEGIN_FILLED : D2D1_FIGURE_BEGIN_HOLLOW;
        ((ID2D1GeometrySink*)sink)->BeginFigure(ToD2D1Point(startPoint), fb);
    }
}

void D2DGeometrySinkAddLine(D2DGeometrySinkRef sink, D2DPoint point) {
    if (sink) {
        ((ID2D1GeometrySink*)sink)->AddLine(ToD2D1Point(point));
    }
}

void D2DGeometrySinkAddBezier(D2DGeometrySinkRef sink, D2DPoint point1, D2DPoint point2, D2DPoint point3) {
    if (sink) {
        D2D1_BEZIER_SEGMENT bs;
        bs.point1 = ToD2D1Point(point1);
        bs.point2 = ToD2D1Point(point2);
        bs.point3 = ToD2D1Point(point3);
        ((ID2D1GeometrySink*)sink)->AddBezier(&bs);
    }
}

void D2DGeometrySinkEndFigure(D2DGeometrySinkRef sink, bool isClosed) {
    if (sink) {
        D2D1_FIGURE_END fe = isClosed ? D2D1_FIGURE_END_CLOSED : D2D1_FIGURE_END_OPEN;
        ((ID2D1GeometrySink*)sink)->EndFigure(fe);
    }
}

void D2DGeometrySinkClose(D2DGeometrySinkRef sink) {
    if (sink) {
        ((ID2D1GeometrySink*)sink)->Close();
    }
}

void D2DGeometrySinkRelease(D2DGeometrySinkRef sink) {
    if (sink) {
        ((ID2D1GeometrySink*)sink)->Release();
    }
}

void D2DGeometryRelease(D2DGeometryRef geometry) {
    if (geometry) {
        ((ID2D1Geometry*)geometry)->Release();
    }
}

#else

D2DPathGeometryRef D2DPathGeometryCreate(D2DFactoryRef factory) {
    StubD2DResource* res = (StubD2DResource*)malloc(sizeof(StubD2DResource));
    if (res) {
        res->refCount = 1;
    }
    return (D2DPathGeometryRef)res;
}

D2DGeometrySinkRef D2DPathGeometryOpen(D2DPathGeometryRef geometry) {
    StubD2DResource* res = (StubD2DResource*)malloc(sizeof(StubD2DResource));
    if (res) {
        res->refCount = 1;
    }
    return (D2DGeometrySinkRef)res;
}

void D2DGeometrySinkBeginFigure(D2DGeometrySinkRef sink, D2DPoint startPoint, bool isFilled) {}
void D2DGeometrySinkAddLine(D2DGeometrySinkRef sink, D2DPoint point) {}
void D2DGeometrySinkAddBezier(D2DGeometrySinkRef sink, D2DPoint point1, D2DPoint point2, D2DPoint point3) {}
void D2DGeometrySinkEndFigure(D2DGeometrySinkRef sink, bool isClosed) {}
void D2DGeometrySinkClose(D2DGeometrySinkRef sink) {}

void D2DGeometrySinkRelease(D2DGeometrySinkRef sink) {
    if (sink) {
        free(sink);
    }
}

void D2DGeometryRelease(D2DGeometryRef geometry) {
    if (geometry) {
        free(geometry);
    }
}

#endif
