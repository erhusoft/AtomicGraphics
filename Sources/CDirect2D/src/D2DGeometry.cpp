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

void D2DGeometrySinkSetFillMode(D2DGeometrySinkRef sink, bool evenOdd) {
    if (sink) {
        ((ID2D1GeometrySink*)sink)->SetFillMode(evenOdd ? D2D1_FILL_MODE_ALTERNATE : D2D1_FILL_MODE_WINDING);
    }
}

namespace {
/// Hands what Direct2D makes, piece by piece, to a reader.
class PathReaderSink final : public ID2D1SimplifiedGeometrySink {
public:
    PathReaderSink(void* context, D2DPathReader reader) : context(context), reader(reader) {}

    ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&references); }
    ULONG STDMETHODCALLTYPE Release() override {
        ULONG left = InterlockedDecrement(&references);
        if (left == 0) delete this;
        return left;
    }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** object) override {
        if (id == __uuidof(IUnknown) || id == __uuidof(ID2D1SimplifiedGeometrySink)) {
            *object = static_cast<ID2D1SimplifiedGeometrySink*>(this);
            AddRef();
            return S_OK;
        }
        *object = NULL;
        return E_NOINTERFACE;
    }

    void STDMETHODCALLTYPE SetFillMode(D2D1_FILL_MODE) override {}
    void STDMETHODCALLTYPE SetSegmentFlags(D2D1_PATH_SEGMENT) override {}
    void STDMETHODCALLTYPE BeginFigure(D2D1_POINT_2F point, D2D1_FIGURE_BEGIN) override {
        D2DPoint p = {point.x, point.y};
        reader(context, 0, &p);
    }
    void STDMETHODCALLTYPE AddLines(const D2D1_POINT_2F* points, UINT32 count) override {
        for (UINT32 i = 0; i < count; i++) {
            D2DPoint p = {points[i].x, points[i].y};
            reader(context, 1, &p);
        }
    }
    void STDMETHODCALLTYPE AddBeziers(const D2D1_BEZIER_SEGMENT* curves, UINT32 count) override {
        for (UINT32 i = 0; i < count; i++) {
            D2DPoint p[3] = {{curves[i].point1.x, curves[i].point1.y}, {curves[i].point2.x, curves[i].point2.y},
                             {curves[i].point3.x, curves[i].point3.y}};
            reader(context, 2, p);
        }
    }
    void STDMETHODCALLTYPE EndFigure(D2D1_FIGURE_END end) override {
        if (end == D2D1_FIGURE_END_CLOSED) reader(context, 3, NULL);
    }
    HRESULT STDMETHODCALLTYPE Close() override { return S_OK; }

private:
    LONG references = 1;
    void* context;
    D2DPathReader reader;
};
}

bool D2DGeometryWiden(D2DFactoryRef factoryRef, D2DGeometryRef geometry, double width, int cap, int join,
                      double miterLimit, void* context, D2DPathReader reader) {
    if (!factoryRef || !geometry || !reader) return false;
    ID2D1Factory* factory = (ID2D1Factory*)factoryRef;
    // Core Graphics: butt, round, square; miter, round, bevel. A miter longer than its limit is beveled there too.
    D2D1_CAP_STYLE caps[] = {D2D1_CAP_STYLE_FLAT, D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_SQUARE};
    D2D1_LINE_JOIN joins[] = {D2D1_LINE_JOIN_MITER_OR_BEVEL, D2D1_LINE_JOIN_ROUND, D2D1_LINE_JOIN_BEVEL};
    D2D1_CAP_STYLE capStyle = caps[(cap >= 0 && cap < 3) ? cap : 0];
    D2D1_STROKE_STYLE_PROPERTIES properties = D2D1::StrokeStyleProperties(
        capStyle, capStyle, capStyle, joins[(join >= 0 && join < 3) ? join : 0], (FLOAT)miterLimit);
    ID2D1StrokeStyle* style = NULL;
    if (FAILED(factory->CreateStrokeStyle(properties, NULL, 0, &style))) return false;
    PathReaderSink* sink = new PathReaderSink(context, reader);
    HRESULT result = ((ID2D1Geometry*)geometry)->Widen((FLOAT)width, style, NULL, D2D1_DEFAULT_FLATTENING_TOLERANCE / 10, sink);
    sink->Release();
    style->Release();
    return SUCCEEDED(result);
}

bool D2DGeometryCombine(D2DGeometryRef geometry, D2DGeometryRef other, int mode, void* context, D2DPathReader reader) {
    if (!geometry || !other || !reader || mode < 0 || mode > 3) return false;
    PathReaderSink* sink = new PathReaderSink(context, reader);
    HRESULT result = ((ID2D1Geometry*)geometry)->CombineWithGeometry(
        (ID2D1Geometry*)other, (D2D1_COMBINE_MODE)mode, NULL, D2D1_DEFAULT_FLATTENING_TOLERANCE / 10, sink);
    sink->Release();
    return SUCCEEDED(result);
}

bool D2DGeometryOutline(D2DGeometryRef geometry, void* context, D2DPathReader reader) {
    if (!geometry || !reader) return false;
    PathReaderSink* sink = new PathReaderSink(context, reader);
    HRESULT result = ((ID2D1Geometry*)geometry)->Outline(NULL, D2D1_DEFAULT_FLATTENING_TOLERANCE / 10, sink);
    sink->Release();
    return SUCCEEDED(result);
}

bool D2DGeometryFillContainsPoint(D2DGeometryRef geometry, D2DPoint point) {
    if (!geometry) return false;
    BOOL contains = FALSE;
    HRESULT result = ((ID2D1Geometry*)geometry)->FillContainsPoint(ToD2D1Point(point), NULL, &contains);
    return SUCCEEDED(result) && contains != FALSE;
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

void D2DGeometrySinkSetFillMode(D2DGeometrySinkRef sink, bool evenOdd) {}

bool D2DGeometryWiden(D2DFactoryRef factory, D2DGeometryRef geometry, double width, int cap, int join,
                      double miterLimit, void* context, D2DPathReader reader) { return false; }

bool D2DGeometryCombine(D2DGeometryRef geometry, D2DGeometryRef other, int mode, void* context, D2DPathReader reader) {
    return false;
}

bool D2DGeometryOutline(D2DGeometryRef geometry, void* context, D2DPathReader reader) { return false; }

bool D2DGeometryFillContainsPoint(D2DGeometryRef geometry, D2DPoint point) { return false; }

#endif
