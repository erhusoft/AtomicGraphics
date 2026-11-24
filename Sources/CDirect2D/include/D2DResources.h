#ifndef D2D_RESOURCES_H
#define D2D_RESOURCES_H

#include "D2DTypes.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Creates a solid color brush on the specified render target.
D2DSolidColorBrushRef D2DCreateSolidColorBrush(D2DRenderTargetRef target, D2DColor color);

/// Updates the color and opacity of an existing solid color brush.
void D2DSolidColorBrushSetColor(D2DSolidColorBrushRef brush, D2DColor color);

/// Releases a solid color brush reference.
void D2DResourceRelease(void* resource);

#ifdef __cplusplus
}
#endif

#endif /* D2D_RESOURCES_H */
