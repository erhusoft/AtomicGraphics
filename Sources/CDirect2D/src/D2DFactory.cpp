#include "../internal/D2DInternal.h"
#include "../include/D2DFactory.h"
#include <stdlib.h>

#if defined(_WIN32)

D2DFactoryRef D2DFactoryCreate(void) {
    ID2D1Factory* factory = NULL;
    D2D1_FACTORY_OPTIONS options;
    options.debugLevel = D2D1_DEBUG_LEVEL_NONE;
    
    HRESULT hr = D2D1CreateFactory(
        D2D1_FACTORY_TYPE_SINGLE_THREADED,
        __uuidof(ID2D1Factory),
        &options,
        (void**)&factory
    );
    
    if (FAILED(hr) || !factory) {
        return NULL;
    }
    return (D2DFactoryRef)factory;
}

void D2DFactoryRelease(D2DFactoryRef factory) {
    if (factory) {
        ((ID2D1Factory*)factory)->Release();
    }
}

#else

D2DFactoryRef D2DFactoryCreate(void) {
    StubD2DFactory* stub = (StubD2DFactory*)malloc(sizeof(StubD2DFactory));
    if (stub) {
        stub->refCount = 1;
    }
    return (D2DFactoryRef)stub;
}

void D2DFactoryRelease(D2DFactoryRef factory) {
    if (factory) {
        free(factory);
    }
}

#endif
