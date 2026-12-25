#ifndef D2D_LAYERED_H
#define D2D_LAYERED_H

#include "D2DTypes.h"

#ifdef __cplusplus
extern "C" {
#endif

/// A target that draws in a bitmap with alpha and shows it in a layered window (`WS_EX_LAYERED`): what is not drawn is
/// see-through, and clicks there go to what is behind. Windows only.
typedef void* D2DLayeredTargetRef;

/// Makes the target for `hwnd`, a window with `WS_EX_LAYERED`, of `size` pixels.
D2DLayeredTargetRef D2DLayeredTargetCreate(D2DFactoryRef factory, void* hwnd, D2DSize size);

void D2DLayeredTargetRelease(D2DLayeredTargetRef target);

/// The ID2D1RenderTarget it draws with, between begin and end.
D2DRenderTargetRef D2DLayeredTargetRenderTarget(D2DLayeredTargetRef target);

/// Starts a frame. The bitmap keeps what the last frame left.
void D2DLayeredTargetBeginDraw(D2DLayeredTargetRef target);

/// Ends the frame and puts it on the screen. Returns 0 (S_OK) on success or the HRESULT.
int32_t D2DLayeredTargetEndDraw(D2DLayeredTargetRef target);

/// Makes the bitmap of another size, see-through.
int32_t D2DLayeredTargetResize(D2DLayeredTargetRef target, D2DSize size);

/// Fills a bubble: a rounded rectangle and, if `hasArrow`, a triangle from its side to `tip`, as one shape with one
/// edge. Under it, a soft shadow of `shadowRadius` points moved down by `shadowOffset`.
void D2DLayeredTargetFillBubble(D2DLayeredTargetRef target, D2DRect body, double radius, bool hasArrow,
                                D2DPoint base1, D2DPoint tip, D2DPoint base2,
                                D2DColor fill, D2DColor border, double borderWidth,
                                D2DColor shadow, double shadowRadius, double shadowOffset);

#ifdef __cplusplus
}
#endif

#endif /* D2D_LAYERED_H */
