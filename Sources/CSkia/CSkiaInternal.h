#pragma once
#include "include/CSkia.h"

#if __has_include("include/core/SkCanvas.h")
#if defined(_WIN32)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#endif

#include "include/core/SkCanvas.h"
#include "include/core/SkColorFilter.h"
#include "include/core/SkColorSpace.h"
#include "include/core/SkFont.h"
#include "include/core/SkImage.h"
#include "include/core/SkPaint.h"
#include "include/core/SkPathBuilder.h"
#include "include/core/SkShader.h"
#include "include/core/SkSurface.h"
#include "include/core/SkTypeface.h"
#include "include/gpu/ganesh/GrDirectContext.h"
#include "include/gpu/ganesh/SkImageGanesh.h"
#include "include/gpu/ganesh/SkSurfaceGanesh.h"

#include <map>
#include <string>
#include <vector>

/// Backend-specific state owned by each platform file (Metal + CoreText on macOS, D3D12 + DirectWrite on Windows).
struct skb_platform;

struct skb_ctx {
    skb_platform *platform = nullptr;
    sk_sp<GrDirectContext> context;
    sk_sp<SkSurface> surface;
    SkCanvas *canvas = nullptr;
    SkPathBuilder path;
    /// Fonts registered via `skb_font`, 1-indexed.
    std::vector<SkFont> fonts;
    std::map<std::string, int> fontIDs;
    sk_sp<SkShader> shader;
    /// Current blend mode as SkBlendMode value, or 100 for plus darker.
    int mode = (int)SkBlendMode::kSrcOver;
    /// Open offscreen surfaces, innermost last, with parent canvas and device-pixel origin.
    struct Offscreen {
        sk_sp<SkSurface> surface;
        SkCanvas *parent;
        int x, y;
        bool clipped;
    };
    std::vector<Offscreen> offscreens;
    /// Origin of the currently active surface in root device pixels.
    int offsetX = 0, offsetY = 0;
    std::map<int, sk_sp<SkImage>> images;
    std::map<int, sk_sp<SkSurface>> backs;
    int nextBack = 1;
    int nextImage = 1;
    int width = 0, height = 0;
};

/// Surface properties used for offscreen and kept surfaces on the active platform.
const SkSurfaceProps &skb_surface_props();
/// Color space for `space` (0 = sRGB, 1 = Display P3).
sk_sp<SkColorSpace> skb_color_space(int space);
/// Validates a blend mode number (SkBlendMode range or 100 for plus darker).
int skb_blend_mode(int mode);
/// Applies `mode` (including CoreGraphics-matching SkSL color burn, color dodge and plus darker) to `p`.
void skb_mix(SkPaint &p, int mode);
/// Builds a standard antialiased paint in `s->mode`.
SkPaint skb_paint(skb_ctx *s, float r, float g, float b, float a);
/// Stores `image` in `s->images` and writes its root device pixel rect to outX/Y/W/H.
int skb_keep_image(skb_ctx *s, sk_sp<SkImage> image, int x, int y, float *outX, float *outY, float *outW, float *outH);
/// Releases all Skia GPU objects held by `s` before platform device teardown.
void skb_release_common(skb_ctx *s, bool abandonContext);

#endif
