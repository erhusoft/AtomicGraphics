#ifndef D2D_FACTORY_H
#define D2D_FACTORY_H

#include "D2DTypes.h"

#ifdef __cplusplus
extern "C" {
#endif

/// Creates a shared Direct2D Factory instance.
D2DFactoryRef D2DFactoryCreate(void);

/// Releases a Direct2D Factory reference.
void D2DFactoryRelease(D2DFactoryRef factory);

#ifdef __cplusplus
}
#endif

#endif /* D2D_FACTORY_H */
