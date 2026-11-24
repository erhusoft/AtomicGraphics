#ifndef D2D_TYPES_H
#define D2D_TYPES_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct D2DPoint_t {
    double x;
    double y;
} D2DPoint;

typedef struct D2DSize_t {
    double width;
    double height;
} D2DSize;

typedef struct D2DRect_t {
    double x;
    double y;
    double width;
    double height;
} D2DRect;

typedef struct D2DRoundedRect_t {
    D2DRect rect;
    double radiusX;
    double radiusY;
} D2DRoundedRect;

typedef struct D2DColor_t {
    double r;
    double g;
    double b;
    double a;
} D2DColor;

typedef struct D2DEllipse_t {
    D2DPoint point;
    double radiusX;
    double radiusY;
} D2DEllipse;

typedef void* D2DFactoryRef;
typedef void* D2DRenderTargetRef;
typedef void* D2DSolidColorBrushRef;
typedef void* D2DGeometryRef;
typedef void* D2DPathGeometryRef;
typedef void* D2DGeometrySinkRef;

#ifdef __cplusplus
}
#endif

#endif /* D2D_TYPES_H */
