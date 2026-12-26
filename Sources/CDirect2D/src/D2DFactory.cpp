#include "../internal/D2DInternal.h"
#include "../include/D2DFactory.h"
#include <stdlib.h>
#if defined(_WIN32)
#include <mutex>

static std::mutex g_factoryMutex;
static ID2D1Factory1* g_sharedFactory = nullptr;

ID2D1Factory1* D2DGetSharedFactory() {
    std::lock_guard<std::mutex> lock(g_factoryMutex);
    if (!g_sharedFactory) {
        D2D1_FACTORY_OPTIONS options = {};
        options.debugLevel = D2D1_DEBUG_LEVEL_NONE;
        D2D1CreateFactory(
            D2D1_FACTORY_TYPE_MULTI_THREADED,
            __uuidof(ID2D1Factory1),
            &options,
            (void**)&g_sharedFactory
        );
    }
    return g_sharedFactory;
}

D2DFactoryRef D2DFactoryCreate(void) {
    ID2D1Factory1* factory = D2DGetSharedFactory();
    if (!factory) return NULL;
    factory->AddRef();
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
