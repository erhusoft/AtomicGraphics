#ifndef D2D_GEOMETRY_H
#define D2D_GEOMETRY_H

#include "D2DTypes.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Creates an ID2D1PathGeometry.
D2DPathGeometryRef D2DPathGeometryCreate(D2DFactoryRef factory);

/// Opens the geometry sink to append figures.
D2DGeometrySinkRef D2DPathGeometryOpen(D2DPathGeometryRef geometry);

/// Begins a figure on the sink.
void D2DGeometrySinkBeginFigure(D2DGeometrySinkRef sink, D2DPoint startPoint, bool isFilled);

/// Adds a line segment to the sink.
void D2DGeometrySinkAddLine(D2DGeometrySinkRef sink, D2DPoint point);

/// Adds a cubic bezier segment to the sink.
void D2DGeometrySinkAddBezier(D2DGeometrySinkRef sink, D2DPoint point1, D2DPoint point2, D2DPoint point3);

/// Ends the current figure.
void D2DGeometrySinkEndFigure(D2DGeometrySinkRef sink, bool isClosed);

/// Closes and finalizes the geometry sink.
void D2DGeometrySinkClose(D2DGeometrySinkRef sink);

/// Releases the geometry sink.
void D2DGeometrySinkRelease(D2DGeometrySinkRef sink);

/// Releases the path geometry.
void D2DGeometryRelease(D2DGeometryRef geometry);

#ifdef __cplusplus
}
#endif

#endif /* D2D_GEOMETRY_H */
