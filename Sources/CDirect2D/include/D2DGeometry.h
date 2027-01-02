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

/// Says how the figures of the geometry are filled: the points with an odd count of crossings, or those around which it
/// turns. Called before the first figure.
void D2DGeometrySinkSetFillMode(D2DGeometrySinkRef sink, bool evenOdd);

/// Hears each piece of a geometry that is read: 0 begins a figure at `points[0]`, 1 is a line to `points[0]`, 2 is a
/// curve through the controls `points[0]` and `points[1]` to `points[2]`, and 3 closes the figure.
typedef void (*D2DPathReader)(void* context, int kind, const D2DPoint* points);

/// The outline of the geometry drawn with a line of `width`. `cap` and `join` have the values of Core Graphics.
bool D2DGeometryWiden(D2DFactoryRef factory, D2DGeometryRef geometry, double width, int cap, int join,
                      double miterLimit, void* context, D2DPathReader reader);

/// The two geometries combined: 0 is what either has, 1 what both have, 2 what only one has, 3 what the first has and
/// the second has not.
bool D2DGeometryCombine(D2DGeometryRef geometry, D2DGeometryRef other, int mode, void* context, D2DPathReader reader);

/// The geometry without figures over each other.
bool D2DGeometryOutline(D2DGeometryRef geometry, void* context, D2DPathReader reader);

/// Whether `point` is inside the filled area of `geometry` using its configured fill mode.
bool D2DGeometryFillContainsPoint(D2DGeometryRef geometry, D2DPoint point);

#ifdef __cplusplus
}
#endif

#endif /* D2D_GEOMETRY_H */
