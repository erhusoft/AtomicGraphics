#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <d2d1_3.h>
#include <d2d1_3helper.h>
#include <d2d1effects_2.h>
#include <d3d11.h>
#include <dwrite.h>
#include <dxgi.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <map>
#include <string>
#include <vector>
#include "../include/CDirect2DCanvas.h"

using Microsoft::WRL::ComPtr;
typedef D2D1::Matrix3x2F Matrix;

// MARK: - Images

static IWICImagingFactory *imaging() {
    static IWICImagingFactory *factory = [] {
        CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        IWICImagingFactory *made = nullptr;
        CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&made));
        return made;
    }();
    return factory;
}

struct D2DCanvasImage {
    std::atomic<int> references{1};
    UINT width = 0, height = 0;
    std::vector<uint8_t> pixels; // Blue, green, red and alpha, premultiplied.
    ComPtr<ID2D1Bitmap1> bitmap;
    ID2D1Device *device = nullptr; // Only to tell whether the bitmap is of another one.
};

D2DCanvasImage *D2DCanvasImageDecode(const uint8_t *bytes, size_t count) {
    IWICImagingFactory *factory = imaging();
    if (!factory || !count || count > MAXDWORD) return nullptr;
    ComPtr<IWICStream> stream;
    ComPtr<IWICBitmapDecoder> decoder;
    ComPtr<IWICBitmapFrameDecode> frame;
    ComPtr<IWICFormatConverter> converter;
    if (FAILED(factory->CreateStream(&stream)) || FAILED(stream->InitializeFromMemory(const_cast<BYTE *>(bytes), (DWORD)count))
        || FAILED(factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder))
        || FAILED(decoder->GetFrame(0, &frame)) || FAILED(factory->CreateFormatConverter(&converter))) return nullptr;
    ComPtr<IWICBitmapSource> source = frame;
    // Photos tell how they are to be turned.
    ComPtr<IWICMetadataQueryReader> metadata;
    PROPVARIANT value;
    PropVariantInit(&value);
    if (SUCCEEDED(frame->GetMetadataQueryReader(&metadata))
        && SUCCEEDED(metadata->GetMetadataByName(L"/app1/ifd/{ushort=274}", &value)) && value.vt == VT_UI2) {
        WICBitmapTransformOptions options = WICBitmapTransformRotate0;
        switch (value.uiVal) {
        case 2: options = WICBitmapTransformFlipHorizontal; break;
        case 3: options = WICBitmapTransformRotate180; break;
        case 4: options = WICBitmapTransformFlipVertical; break;
        case 5: options = (WICBitmapTransformOptions)(WICBitmapTransformRotate90 | WICBitmapTransformFlipHorizontal); break;
        case 6: options = WICBitmapTransformRotate90; break;
        case 7: options = (WICBitmapTransformOptions)(WICBitmapTransformRotate270 | WICBitmapTransformFlipHorizontal); break;
        case 8: options = WICBitmapTransformRotate270; break;
        }
        ComPtr<IWICBitmapFlipRotator> rotator;
        ComPtr<IWICBitmap> whole;
        // Turning asks for the pixels in any order, which a decoder is slow at.
        if (options != WICBitmapTransformRotate0 && SUCCEEDED(factory->CreateBitmapFromSource(source.Get(), WICBitmapCacheOnLoad, &whole))
            && SUCCEEDED(factory->CreateBitmapFlipRotator(&rotator)) && SUCCEEDED(rotator->Initialize(whole.Get(), options))) source = rotator;
    }
    PropVariantClear(&value);
    if (FAILED(converter->Initialize(source.Get(), GUID_WICPixelFormat32bppPBGRA, WICBitmapDitherTypeNone, nullptr, 0,
                                     WICBitmapPaletteTypeCustom))) return nullptr;
    auto image = new D2DCanvasImage;
    converter->GetSize(&image->width, &image->height);
    image->pixels.resize((size_t)image->width * image->height * 4);
    if (image->pixels.empty() || FAILED(converter->CopyPixels(nullptr, image->width * 4, (UINT)image->pixels.size(), image->pixels.data()))) {
        delete image;
        return nullptr;
    }
    return image;
}

D2DCanvasImage *D2DCanvasImageCreate(const uint8_t *from, uint32_t width, uint32_t height) {
    if (!width || !height) return nullptr;
    auto image = new D2DCanvasImage;
    image->width = width;
    image->height = height;
    image->pixels.resize((size_t)width * height * 4);
    uint8_t *to = image->pixels.data();
    for (size_t i = 0; i < image->pixels.size(); i += 4) {
        unsigned alpha = from[i + 3];
        to[i] = (uint8_t)((from[i + 2] * alpha + 127) / 255);
        to[i + 1] = (uint8_t)((from[i + 1] * alpha + 127) / 255);
        to[i + 2] = (uint8_t)((from[i] * alpha + 127) / 255);
        to[i + 3] = (uint8_t)alpha;
    }
    return image;
}

void D2DCanvasImageRelease(D2DCanvasImage *image) {
    if (image && --image->references == 0) delete image;
}

void D2DCanvasImageGetSize(D2DCanvasImage *image, uint32_t *width, uint32_t *height) {
    *width = image->width;
    *height = image->height;
}

const uint8_t *D2DCanvasImageGetPixels(D2DCanvasImage *image) {
    return image && !image->pixels.empty() ? image->pixels.data() : nullptr;
}

// MARK: - Canvas

namespace {

enum Blend {
    Normal, Multiply, Screen, Overlay, Darken, Lighten, ColorDodge, ColorBurn, SoftLight, HardLight, Difference, Exclusion,
    Hue, Saturation, Color, Luminosity, SourceAtop, DestinationOver, DestinationOut, PlusDarker, PlusLighter,
    SourceIn, SourceOut, DestinationIn, DestinationAtop, Xor, Copy, Clear
};

/// How the colors of what is over mix, or false when only the coverage does.
bool mixing(int mode, D2D1_BLEND_MODE &found) {
    switch (mode) {
    case Multiply: found = D2D1_BLEND_MODE_MULTIPLY; return true;
    case Screen: found = D2D1_BLEND_MODE_SCREEN; return true;
    case Overlay: found = D2D1_BLEND_MODE_OVERLAY; return true;
    case Darken: found = D2D1_BLEND_MODE_DARKEN; return true;
    case Lighten: found = D2D1_BLEND_MODE_LIGHTEN; return true;
    case ColorDodge: found = D2D1_BLEND_MODE_COLOR_DODGE; return true;
    case ColorBurn: found = D2D1_BLEND_MODE_COLOR_BURN; return true;
    case SoftLight: found = D2D1_BLEND_MODE_SOFT_LIGHT; return true;
    case HardLight: found = D2D1_BLEND_MODE_HARD_LIGHT; return true;
    case Difference: found = D2D1_BLEND_MODE_DIFFERENCE; return true;
    case Exclusion: found = D2D1_BLEND_MODE_EXCLUSION; return true;
    case Hue: found = D2D1_BLEND_MODE_HUE; return true;
    case Saturation: found = D2D1_BLEND_MODE_SATURATION; return true;
    case Color: found = D2D1_BLEND_MODE_COLOR; return true;
    case Luminosity: found = D2D1_BLEND_MODE_LUMINOSITY; return true;
    case PlusDarker: found = D2D1_BLEND_MODE_LINEAR_BURN; return true;
    default: return false;
    }
}

D2D1_COMPOSITE_MODE compositing(int mode) {
    switch (mode) {
    case SourceAtop: return D2D1_COMPOSITE_MODE_SOURCE_ATOP;
    case DestinationOver: return D2D1_COMPOSITE_MODE_DESTINATION_OVER;
    case DestinationOut: return D2D1_COMPOSITE_MODE_DESTINATION_OUT;
    case PlusLighter: return D2D1_COMPOSITE_MODE_PLUS;
    case SourceIn: return D2D1_COMPOSITE_MODE_SOURCE_IN;
    case SourceOut: return D2D1_COMPOSITE_MODE_SOURCE_OUT;
    case DestinationIn: return D2D1_COMPOSITE_MODE_DESTINATION_IN;
    case DestinationAtop: return D2D1_COMPOSITE_MODE_DESTINATION_ATOP;
    case Xor: return D2D1_COMPOSITE_MODE_XOR;
    case Copy: return D2D1_COMPOSITE_MODE_SOURCE_COPY;
    default: return D2D1_COMPOSITE_MODE_SOURCE_OVER;
    }
}

D2D1_COLOR_F color(const double *c) { return D2D1::ColorF((float)c[0], (float)c[1], (float)c[2], (float)c[3]); }
D2D1_POINT_2F point(double x, double y) { return D2D1::Point2F((float)x, (float)y); }

enum class Push : uint8_t { Rect, Layer };

struct State {
    Matrix matrix = Matrix::Identity();
    float opacity = 1;
    int blend = Normal;
    size_t pushes = 0;
};

/// Something being drawn apart, or the canvas itself.
struct Level {
    ComPtr<ID2D1DeviceContext> context;
    ComPtr<ID2D1CommandList> list;
    ComPtr<ID2D1SolidColorBrush> brush;
    std::vector<Push> pushes;
    std::vector<ComPtr<ID2D1Layer>> layers;
    std::vector<State> outer;
    State state;
};

} // namespace

struct D2DCanvas {
    ComPtr<ID2D1Factory1> factory;
    ComPtr<ID2D1Device> device;
    ComPtr<ID2D1RenderTarget> target;
    ComPtr<ID2D1Bitmap1> bitmap;
    ComPtr<ID2D1Device> ownDevice; // For bitmaps without a window.
    UINT width = 0, height = 0;
    double scale = 1;
    std::vector<Level> levels;
    std::vector<ComPtr<ID2D1DeviceContext>> spare;
    std::vector<ComPtr<ID2D1SolidColorBrush>> spareBrushes;
    std::map<std::string, ComPtr<ID2D1Bitmap1>> conics;
    std::map<std::string, ComPtr<ID2D1GradientStopCollection>> gradients;
    std::map<std::string, ComPtr<ID2D1StrokeStyle1>> strokes;

    Level &top() { return levels.back(); }
    ID2D1DeviceContext *dc() { return levels.back().context.Get(); }
    State &state() { return levels.back().state; }

    void forget() {
        levels.clear(); spare.clear(); spareBrushes.clear(); conics.clear(); gradients.clear(); strokes.clear();
        bitmap.Reset(); target.Reset(); device.Reset(); factory.Reset();
    }

    bool open(ID2D1Image *image, ID2D1CommandList *list, const State &state) {
        Level level;
        if (!spare.empty()) {
            level.context = spare.back(); level.brush = spareBrushes.back();
            spare.pop_back(); spareBrushes.pop_back();
        } else {
            if (FAILED(device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &level.context))) return false;
            level.context->CreateSolidColorBrush(D2D1::ColorF(0, 0, 0), &level.brush);
            // The letters are smoothed as on the Mac: in grays, not in the colors of the screen.
            level.context->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
        }
        level.list = list;
        level.state = state;
        level.context->SetTarget(image);
        level.context->BeginDraw();
        level.context->SetTransform(state.matrix);
        levels.push_back(std::move(level));
        return true;
    }

    HRESULT close() {
        Level &level = top();
        popTo(0);
        HRESULT result = level.context->EndDraw();
        level.context->SetTarget(nullptr);
        if (level.list) level.list->Close();
        spare.push_back(level.context);
        spareBrushes.push_back(level.brush);
        levels.pop_back();
        return result;
    }

    void popTo(size_t count) {
        auto &pushes = top().pushes;
        auto &layers = top().layers;
        while (pushes.size() > count) {
            if (pushes.back() == Push::Rect) {
                dc()->PopAxisAlignedClip();
            } else {
                dc()->PopLayer();
                if (!layers.empty()) layers.pop_back();
            }
            pushes.pop_back();
        }
        state().pushes = pushes.size();
    }

    void pushed(Push kind) {
        top().pushes.push_back(kind);
        state().pushes = top().pushes.size();
    }

    void pushLayer(const D2D1_LAYER_PARAMETERS1 &params) {
        ComPtr<ID2D1Layer> layer;
        // Command lists require a null layer; bitmap device contexts get a distinct layer resource
        // kept alive until PopLayer so nested layers never collide with D2DERR_LAYER_ALREADY_IN_USE.
        if (!top().list) dc()->CreateLayer(nullptr, &layer);
        dc()->PushLayer(params, layer.Get());
        top().layers.push_back(layer);
        pushed(Push::Layer);
    }

    void save() { top().outer.push_back(state()); }
    void restore() {
        if (top().outer.empty()) return;
        State last = top().outer.back();
        top().outer.pop_back();
        popTo(last.pushes);
        state() = last;
        dc()->SetTransform(last.matrix);
    }

    /// Starts a group whose drawings are kept as they are told, in the same coordinates.
    bool beginApart(bool isLocal = false) {
        ComPtr<ID2D1CommandList> list;
        if (FAILED(dc()->CreateCommandList(&list))) return false;
        State inside;
        if (!isLocal) inside.matrix = state().matrix;
        return open(list.Get(), list.Get(), inside);
    }

    ComPtr<ID2D1CommandList> endApart() {
        ComPtr<ID2D1CommandList> list = top().list;
        close();
        return list;
    }

    /// Puts an image in the pixels of the level, mixed as `mode` says.
    void put(ID2D1Image *image, int mode, double opacity) {
        if (!image) return;
        auto context = dc();
        context->SetTransform(Matrix::Identity());
        bool isFaded = opacity < 1;
        ComPtr<ID2D1Effect> faded;
        ComPtr<ID2D1Image> shown = image;
        if (isFaded && SUCCEEDED(context->CreateEffect(CLSID_D2D1Opacity, &faded))) {
            faded->SetInput(0, image);
            faded->SetValue(D2D1_OPACITY_PROP_OPACITY, (float)opacity);
            faded->GetOutput(&shown);
        }
        D2D1_BLEND_MODE mix;
        ComPtr<ID2D1DeviceContext6> newer;
        if (mode == Clear) {
            context->DrawImage(shown.Get(), D2D1_INTERPOLATION_MODE_LINEAR, D2D1_COMPOSITE_MODE_DESTINATION_OUT);
        } else if (mixing(mode, mix) && SUCCEEDED(context->QueryInterface(IID_PPV_ARGS(&newer)))) {
            newer->BlendImage(shown.Get(), mix, nullptr, nullptr, D2D1_INTERPOLATION_MODE_LINEAR);
        } else {
            context->DrawImage(shown.Get(), D2D1_INTERPOLATION_MODE_LINEAR, compositing(mode));
        }
        context->SetTransform(state().matrix);
    }

    /// Draws something, apart when it is mixed in a way of its own.
    template <typename Draw> void paint(Draw draw) {
        int mode = state().blend;
        if (mode == Normal) return draw(dc(), state().opacity);
        double opacity = state().opacity;
        if (!beginApart()) return;
        draw(dc(), 1.0f);
        auto list = endApart();
        put(list.Get(), mode, opacity);
    }

    static std::string key(const void *data, size_t size) { return std::string((const char *)data, size); }

    ComPtr<ID2D1GradientStopCollection> stops(const D2DCanvasPaint &paint) {
        std::string name = key(paint.stops, paint.stopCount * 5 * sizeof(double));
        auto known = gradients.find(name);
        if (known != gradients.end()) return known->second;
        std::vector<D2D1_GRADIENT_STOP> all(paint.stopCount);
        for (size_t i = 0; i < paint.stopCount; i++) all[i] = {(float)paint.stops[i * 5], color(paint.stops + i * 5 + 1)};
        ComPtr<ID2D1GradientStopCollection> made;
        dc()->CreateGradientStopCollection(all.data(), (UINT32)all.size(), D2D1_GAMMA_2_2, D2D1_EXTEND_MODE_CLAMP, &made);
        if (gradients.size() >= 256) gradients.clear();
        gradients[name] = made;
        return made;
    }

    /// The colors around a point. Direct2D has no gradient that turns: this is a picture of one.
    ComPtr<ID2D1Bitmap1> conic(const D2DCanvasPaint &paint) {
        std::string name = key(paint.stops, paint.stopCount * 5 * sizeof(double));
        auto known = conics.find(name);
        if (known != conics.end()) return known->second;
        const int side = 512, steps = 2048;
        std::vector<uint32_t> table(steps + 1), pixels(side * side);
        for (int i = 0; i <= steps; i++) {
            double t = std::min(1.0, (i + 0.5) / steps), c[4];
            size_t after = 0;
            while (after < paint.stopCount && paint.stops[after * 5] < t) after++;
            const double *high = paint.stops + std::min(after, paint.stopCount - 1) * 5, *low = after ? paint.stops + (after - 1) * 5 : high;
            double span = high[0] - low[0], f = span > 0 ? (t - low[0]) / span : 1;
            for (int k = 0; k < 4; k++) c[k] = std::clamp(low[k + 1] + (high[k + 1] - low[k + 1]) * f, 0.0, 1.0);
            auto part = [&](double v) { return (uint32_t)std::lround(v * c[3] * 255); };
            table[i] = (uint32_t)std::lround(c[3] * 255) << 24 | part(c[0]) << 16 | part(c[1]) << 8 | part(c[2]);
        }
        const double turn = 6.283185307179586;
        for (int y = 0; y < side; y++) for (int x = 0; x < side; x++) {
            double angle = std::atan2(y + 0.5 - side / 2.0, x + 0.5 - side / 2.0);
            if (angle < 0) angle += turn;
            pixels[y * side + x] = table[(int)(angle / turn * steps)];
        }
        ComPtr<ID2D1Bitmap1> made;
        dc()->CreateBitmap(D2D1::SizeU(side, side), pixels.data(), side * 4,
                           D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_NONE, D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED)), &made);
        if (conics.size() >= 16) conics.clear();
        conics[name] = made;
        return made;
    }

    ComPtr<ID2D1Brush> brush(const D2DCanvasPaint &paint, float opacity, D2D1_RECT_F over) {
        ComPtr<ID2D1Brush> result;
        if (paint.kind == D2DCanvasSolid || !paint.stopCount) {
            auto plain = top().brush;
            plain->SetColor(color(paint.color));
            plain->SetOpacity(opacity);
            return plain;
        }
        const double *v = paint.values;
        auto look = D2D1::BrushProperties(opacity);
        if (paint.kind == D2DCanvasLinear) {
            auto all = stops(paint);
            ComPtr<ID2D1LinearGradientBrush> made;
            if (all) dc()->CreateLinearGradientBrush(D2D1::LinearGradientBrushProperties(point(v[0], v[1]), point(v[2], v[3])), look, all.Get(), &made);
            result = made;
        } else if (paint.kind == D2DCanvasRadial) {
            // Those here start at the center: the first radius moves the places.
            std::vector<double> moved(paint.stops, paint.stops + paint.stopCount * 5);
            if (v[3] > 0) {
                for (size_t i = 0; i < paint.stopCount; i++) moved[i * 5] = (v[2] + moved[i * 5] * (v[3] - v[2])) / v[3];
            }
            D2DCanvasPaint inner = paint;
            inner.stops = moved.data();
            auto all = stops(inner);
            ComPtr<ID2D1RadialGradientBrush> made;
            if (all) dc()->CreateRadialGradientBrush(D2D1::RadialGradientBrushProperties(point(v[0], v[1]), point(0, 0), (float)v[3], (float)(v[3] * v[4])),
                                                     look, all.Get(), &made);
            result = made;
        } else {
            auto picture = conic(paint);
            double x = std::max(std::abs(over.left - v[0]), std::abs(over.right - v[0]));
            double y = std::max(std::abs(over.top - v[1]), std::abs(over.bottom - v[1]));
            float grown = (float)(std::max(1.0, std::hypot(x, y)) * 2 / 508);
            look.transform = Matrix::Translation(-256, -256) * Matrix::Scale(grown, grown)
                * Matrix::Rotation((float)(v[2] * 57.29577951308232)) * Matrix::Translation((float)v[0], (float)v[1]);
            ComPtr<ID2D1BitmapBrush1> made;
            if (picture) dc()->CreateBitmapBrush(picture.Get(), D2D1::BitmapBrushProperties1(D2D1_EXTEND_MODE_CLAMP, D2D1_EXTEND_MODE_CLAMP,
                                                                                            D2D1_INTERPOLATION_MODE_LINEAR), look, &made);
            result = made;
        }
        if (!result) result = brush(D2DCanvasPaint{}, 0, over);
        return result;
    }

    ComPtr<ID2D1PathGeometry> geometry(const D2DCanvasPath &path) {
        ComPtr<ID2D1PathGeometry> made;
        ComPtr<ID2D1GeometrySink> sink;
        ComPtr<ID2D1Factory> maker;
        device->GetFactory(&maker);
        if (FAILED(maker->CreatePathGeometry(&made)) || FAILED(made->Open(&sink))) return nullptr;
        sink->SetFillMode(path.isEvenOdd ? D2D1_FILL_MODE_ALTERNATE : D2D1_FILL_MODE_WINDING);
        const double *p = path.points;
        bool isOpen = false;
        D2D1_POINT_2F start = point(0, 0);
        auto begin = [&] { if (!isOpen) { sink->BeginFigure(start, D2D1_FIGURE_BEGIN_FILLED); isOpen = true; } };
        for (size_t i = 0; i < path.count; i++) {
            switch (path.verbs[i]) {
            case D2DCanvasMove:
                if (isOpen) sink->EndFigure(D2D1_FIGURE_END_OPEN);
                isOpen = false;
                start = point(p[0], p[1]);
                p += 2;
                break;
            case D2DCanvasLine: begin(); sink->AddLine(point(p[0], p[1])); p += 2; break;
            case D2DCanvasQuad: begin(); sink->AddQuadraticBezier(D2D1::QuadraticBezierSegment(point(p[0], p[1]), point(p[2], p[3]))); p += 4; break;
            case D2DCanvasCubic:
                begin();
                sink->AddBezier(D2D1::BezierSegment(point(p[0], p[1]), point(p[2], p[3]), point(p[4], p[5])));
                p += 6;
                break;
            default:
                if (isOpen) sink->EndFigure(D2D1_FIGURE_END_CLOSED);
                isOpen = false;
            }
        }
        if (isOpen) sink->EndFigure(D2D1_FIGURE_END_OPEN);
        return SUCCEEDED(sink->Close()) ? made : nullptr;
    }

    ComPtr<ID2D1StrokeStyle1> style(const D2DCanvasStroke &stroke) {
        if (stroke.dashCount == 0 && stroke.cap == 0 && stroke.join == 0 && stroke.miterLimit == 10.0) {
            return nullptr;
        }
        std::vector<float> dash;
        // Its lengths are told in widths of the line.
        for (size_t i = 0; i < stroke.dashCount; i++) dash.push_back((float)(stroke.dash[i] / std::max(stroke.width, 1e-6)));
        if (dash.size() % 2) dash.insert(dash.end(), dash.begin(), dash.end());
        if (std::all_of(dash.begin(), dash.end(), [](float v) { return v <= 0; })) dash.clear();
        float phase = (float)(stroke.dashPhase / std::max(stroke.width, 1e-6)), limit = (float)stroke.miterLimit;
        std::string name = key(dash.data(), dash.size() * sizeof(float)) + key(&phase, 4) + key(&limit, 4) + (char)stroke.cap + (char)stroke.join;
        auto known = strokes.find(name);
        if (known != strokes.end()) return known->second;
        auto cap = stroke.cap == 1 ? D2D1_CAP_STYLE_ROUND : stroke.cap == 2 ? D2D1_CAP_STYLE_SQUARE : D2D1_CAP_STYLE_FLAT;
        auto join = stroke.join == 1 ? D2D1_LINE_JOIN_ROUND : stroke.join == 2 ? D2D1_LINE_JOIN_BEVEL : D2D1_LINE_JOIN_MITER_OR_BEVEL;
        ComPtr<ID2D1Factory> maker;
        ComPtr<ID2D1Factory1> newer;
        ComPtr<ID2D1StrokeStyle1> made;
        device->GetFactory(&maker);
        if (SUCCEEDED(maker.As(&newer)))
            newer->CreateStrokeStyle(D2D1::StrokeStyleProperties1(cap, cap, cap, join, limit, dash.empty() ? D2D1_DASH_STYLE_SOLID : D2D1_DASH_STYLE_CUSTOM, phase),
                                     dash.empty() ? nullptr : dash.data(), (UINT32)dash.size(), &made);
        if (strokes.size() >= 128) strokes.clear();
        strokes[name] = made;
        return made;
    }

    ID2D1Bitmap1 *native(D2DCanvasImage *image) {
        if (image->device != device.Get() || !image->bitmap) {
            image->bitmap.Reset();
            image->device = device.Get();
            dc()->CreateBitmap(D2D1::SizeU(image->width, image->height), image->pixels.data(), image->width * 4,
                               D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_NONE, D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED)),
                               &image->bitmap);
        }
        return image->bitmap.Get();
    }

    bool isUpright() { auto &m = state().matrix; return m._12 == 0 && m._21 == 0; }

    /// How many pixels a point takes.
    double grown() {
        auto &m = state().matrix;
        return std::max(std::hypot(m._11, m._12), std::hypot(m._21, m._22));
    }

    ComPtr<ID2D1Effect> effect(REFCLSID kind, ID2D1Image *input) {
        ComPtr<ID2D1Effect> made;
        if (SUCCEEDED(dc()->CreateEffect(kind, &made)) && input) made->SetInput(0, input);
        return made;
    }
};

D2DCanvas *D2DCanvasCreate(void) { return new D2DCanvas; }
void D2DCanvasDestroy(D2DCanvas *canvas) { delete canvas; }

static bool makeBitmap(D2DCanvas *c, UINT width, UINT height) {
    ComPtr<ID2D1DeviceContext> context;
    if (FAILED(c->device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &context))) return false;
    auto format = D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED);
    c->bitmap.Reset();
    if (FAILED(context->CreateBitmap(D2D1::SizeU(width, height), nullptr, 0, D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_TARGET, format), &c->bitmap))) return false;
    c->width = width;
    c->height = height;
    return true;
}

static bool start(D2DCanvas *c, double scale) {
    c->scale = scale;
    State state;
    state.matrix = Matrix::Scale((float)scale, (float)scale);
    return c->open(c->bitmap.Get(), nullptr, state);
}

bool D2DCanvasBegin(D2DCanvas *c, void *target, uint32_t width, uint32_t height, double scale, bool *keeps) {
    *keeps = true;
    if (!width || !height) return false;
    auto given = (ID2D1RenderTarget *)target;
    if (c->target.Get() != given || !c->device) {
        c->forget();
        ComPtr<ID2D1DeviceContext> context;
        if (FAILED(given->QueryInterface(IID_PPV_ARGS(&context)))) return false;
        context->GetDevice(&c->device);
        c->target = given;
    }
    if (!c->bitmap || c->width != width || c->height != height) {
        *keeps = false;
        if (!makeBitmap(c, width, height)) return false;
    }
    if (c->scale != scale) *keeps = false;
    c->levels.clear();
    return start(c, scale);
}

bool D2DCanvasEnd(D2DCanvas *c, double x, double y) {
    while (c->levels.size() > 1) c->endApart();
    if (c->levels.empty()) return false;
    HRESULT result = c->close();
    if (FAILED(result)) { c->forget(); return false; }
    c->target->DrawBitmap(c->bitmap.Get(), D2D1::RectF((float)x, (float)y, (float)(x + c->width / c->scale), (float)(y + c->height / c->scale)),
                          1, c->scale == 1 ? D2D1_BITMAP_INTERPOLATION_MODE_NEAREST_NEIGHBOR : D2D1_BITMAP_INTERPOLATION_MODE_LINEAR);
    return true;
}

bool D2DCanvasBeginBitmap(D2DCanvas *c, uint32_t width, uint32_t height, double scale) {
    if (!c->ownDevice) {
        ComPtr<ID3D11Device> card;
        ComPtr<IDXGIDevice> dxgi;
        ComPtr<ID2D1Factory1> factory;
        UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
        if (FAILED(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, flags, nullptr, 0, D3D11_SDK_VERSION, &card, nullptr, nullptr))
            && FAILED(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, flags, nullptr, 0, D3D11_SDK_VERSION, &card, nullptr, nullptr))) return false;
        if (FAILED(card.As(&dxgi)) || FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, IID_PPV_ARGS(factory.GetAddressOf())))
            || FAILED(factory->CreateDevice(dxgi.Get(), &c->ownDevice))) return false;
    }
    if (c->device.Get() != c->ownDevice.Get()) {
        c->forget();
        c->device = c->ownDevice;
    }
    if (!c->bitmap || c->width != width || c->height != height) {
        if (!makeBitmap(c, width, height)) return false;
    }
    c->levels.clear();
    if (!start(c, scale)) return false;
    c->dc()->Clear(D2D1::ColorF(0, 0, 0, 0));
    return true;
}

bool D2DCanvasEndBitmap(D2DCanvas *c, uint8_t *pixels) {
    while (c->levels.size() > 1) c->endApart();
    if (c->levels.empty() || FAILED(c->close())) return false;
    ComPtr<ID2D1DeviceContext> context;
    ComPtr<ID2D1Bitmap1> copy;
    D2D1_MAPPED_RECT map;
    auto format = D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED);
    if (FAILED(c->device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &context))
        || FAILED(context->CreateBitmap(D2D1::SizeU(c->width, c->height), nullptr, 0,
                                        D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_CPU_READ | D2D1_BITMAP_OPTIONS_CANNOT_DRAW, format), &copy))
        || FAILED(copy->CopyFromBitmap(nullptr, c->bitmap.Get(), nullptr)) || FAILED(copy->Map(D2D1_MAP_OPTIONS_READ, &map))) return false;
    for (UINT y = 0; y < c->height; y++) memcpy(pixels + (size_t)y * c->width * 4, map.bits + (size_t)y * map.pitch, (size_t)c->width * 4);
    copy->Unmap();
    return true;
}

void D2DCanvasBeginArea(D2DCanvas *c, double x, double y, double width, double height) {
    c->save();
    D2DCanvasClipRect(c, x, y, width, height);
    c->dc()->Clear(D2D1::ColorF(0, 0, 0, 0));
}
void D2DCanvasEndArea(D2DCanvas *c) { c->restore(); }

void D2DCanvasSave(D2DCanvas *c) { c->save(); }
void D2DCanvasRestore(D2DCanvas *c) { c->restore(); }

void D2DCanvasConcatenate(D2DCanvas *c, double a, double b, double cc, double d, double tx, double ty) {
    c->state().matrix = Matrix((float)a, (float)b, (float)cc, (float)d, (float)tx, (float)ty) * c->state().matrix;
    c->dc()->SetTransform(c->state().matrix);
}
void D2DCanvasSetOpacity(D2DCanvas *c, double opacity) { c->state().opacity = (float)std::clamp(opacity, 0.0, 1.0); }
void D2DCanvasSetBlend(D2DCanvas *c, int32_t mode) { c->state().blend = mode; }
void D2DCanvasGetMatrix(D2DCanvas *c, double *v) {
    auto &m = c->state().matrix;
    v[0] = m._11; v[1] = m._12; v[2] = m._21; v[3] = m._22; v[4] = m._31; v[5] = m._32;
}

namespace {
    /// Detects the straight line of two points, when the path is only `move` and `line`.
    bool detectLine(const D2DCanvasPath &path, D2D1_POINT_2F &from, D2D1_POINT_2F &to) {
        if (path.count != 2 || path.verbs[0] != D2DCanvasMove || path.verbs[1] != D2DCanvasLine) return false;
        from = D2D1::Point2F((float)path.points[0], (float)path.points[1]);
        to = D2D1::Point2F((float)path.points[2], (float)path.points[3]);
        return true;
    }

    /// Detects the canonical ellipse of `Path(ellipseIn:)`: a move to the right end, four quarters with the
    /// controls at the kappa of the circle, and a close. Drawing it as an ellipse spares building a path
    /// geometry for every circle of the canvas in every frame.
    bool detectEllipse(const D2DCanvasPath &path, D2D1_ELLIPSE &out) {
        if (path.count != 6) return false;
        const D2DCanvasVerb wanted[] = {D2DCanvasMove, D2DCanvasCubic, D2DCanvasCubic, D2DCanvasCubic, D2DCanvasCubic, D2DCanvasClose};
        for (size_t i = 0; i < 6; i++) if (path.verbs[i] != wanted[i]) return false;
        const double *p = path.points;
        double cx = (p[12] + p[18]) / 2, cy = (p[13] + p[19]) / 2;
        double rx = std::abs(p[0] - cx), ry = std::abs(p[7] - cy);
        if (!(rx > 0) || !(ry > 0)) return false;
        const double k = 0.5522847498307935;
        double eps = (rx + ry) * 1e-9 + 1e-9;
        auto close = [eps](double got, double want) { return std::abs(got - want) <= eps; };
        if (!close(p[0], cx + rx) || !close(p[1], cy)) return false;
        if (!close(p[2], cx + rx) || !close(p[3], cy + k * ry)) return false;
        if (!close(p[4], cx + k * rx) || !close(p[5], cy + ry)) return false;
        if (!close(p[6], cx) || !close(p[7], cy + ry)) return false;
        if (!close(p[8], cx - k * rx) || !close(p[9], cy + ry)) return false;
        if (!close(p[10], cx - rx) || !close(p[11], cy + k * ry)) return false;
        if (!close(p[12], cx - rx) || !close(p[13], cy)) return false;
        if (!close(p[14], cx - rx) || !close(p[15], cy - k * ry)) return false;
        if (!close(p[16], cx - k * rx) || !close(p[17], cy - ry)) return false;
        if (!close(p[18], cx) || !close(p[19], cy - ry)) return false;
        if (!close(p[20], cx + k * rx) || !close(p[21], cy - ry)) return false;
        if (!close(p[22], cx + rx) || !close(p[23], cy - k * ry)) return false;
        if (!close(p[24], cx + rx) || !close(p[25], cy)) return false;
        out = D2D1::Ellipse(D2D1::Point2F((float)cx, (float)cy), (float)rx, (float)ry);
        return true;
    }
}

void D2DCanvasFill(D2DCanvas *c, const D2DCanvasPath *path, const D2DCanvasPaint *paint) {
    D2D1_ELLIPSE ellipse;
    if (detectEllipse(*path, ellipse)) {
        D2D1_RECT_F over = D2D1::RectF(ellipse.point.x - ellipse.radiusX, ellipse.point.y - ellipse.radiusY,
                                       ellipse.point.x + ellipse.radiusX, ellipse.point.y + ellipse.radiusY);
        return c->paint([&](ID2D1DeviceContext *dc, float opacity) { dc->FillEllipse(ellipse, c->brush(*paint, opacity, over).Get()); });
    }
    auto shape = c->geometry(*path);
    if (!shape) return;
    D2D1_RECT_F over = {};
    if (paint->kind == D2DCanvasConic) shape->GetBounds(nullptr, &over);
    c->paint([&](ID2D1DeviceContext *dc, float opacity) { dc->FillGeometry(shape.Get(), c->brush(*paint, opacity, over).Get()); });
}
void D2DCanvasFillRect(D2DCanvas *c, double x, double y, double width, double height, const D2DCanvasPaint *paint) {
    auto over = D2D1::RectF((float)x, (float)y, (float)(x + width), (float)(y + height));
    c->paint([&](ID2D1DeviceContext *dc, float opacity) { dc->FillRectangle(over, c->brush(*paint, opacity, over).Get()); });
}
void D2DCanvasFillRounded(D2DCanvas *c, double x, double y, double width, double height, double radius, const D2DCanvasPaint *paint) {
    auto over = D2D1::RectF((float)x, (float)y, (float)(x + width), (float)(y + height));
    c->paint([&](ID2D1DeviceContext *dc, float opacity) {
        dc->FillRoundedRectangle(D2D1::RoundedRect(over, (float)radius, (float)radius), c->brush(*paint, opacity, over).Get());
    });
}
void D2DCanvasFillEllipse(D2DCanvas *c, double cx, double cy, double rx, double ry, const D2DCanvasPaint *paint) {
    auto ellipse = D2D1::Ellipse(D2D1::Point2F((float)cx, (float)cy), (float)rx, (float)ry);
    auto over = D2D1::RectF((float)(cx - rx), (float)(cy - ry), (float)(cx + rx), (float)(cy + ry));
    c->paint([&](ID2D1DeviceContext *dc, float opacity) { dc->FillEllipse(ellipse, c->brush(*paint, opacity, over).Get()); });
}
void D2DCanvasStrokeEllipse(D2DCanvas *c, double cx, double cy, double rx, double ry, const D2DCanvasPaint *paint, const D2DCanvasStroke *stroke) {
    auto style = c->style(*stroke);
    auto ellipse = D2D1::Ellipse(D2D1::Point2F((float)cx, (float)cy), (float)rx, (float)ry);
    auto over = D2D1::RectF((float)(cx - rx - stroke->width), (float)(cy - ry - stroke->width),
                            (float)(cx + rx + stroke->width), (float)(cy + ry + stroke->width));
    c->paint([&](ID2D1DeviceContext *dc, float opacity) {
        dc->DrawEllipse(ellipse, c->brush(*paint, opacity, over).Get(), (float)stroke->width, style.Get());
    });
}
void D2DCanvasDrawLine(D2DCanvas *c, double x0, double y0, double x1, double y1, const D2DCanvasPaint *paint, const D2DCanvasStroke *stroke) {
    auto style = c->style(*stroke);
    auto from = D2D1::Point2F((float)x0, (float)y0);
    auto to = D2D1::Point2F((float)x1, (float)y1);
    auto over = D2D1::RectF((float)(std::min(x0, x1) - stroke->width), (float)(std::min(y0, y1) - stroke->width),
                            (float)(std::max(x0, x1) + stroke->width), (float)(std::max(y0, y1) + stroke->width));
    c->paint([&](ID2D1DeviceContext *dc, float opacity) {
        dc->DrawLine(from, to, c->brush(*paint, opacity, over).Get(), (float)stroke->width, style.Get());
    });
}
void D2DCanvasDrawRGBA(D2DCanvas *c, const uint8_t *pixels, uint32_t width, uint32_t height, double x, double y) {
    if (!pixels || !width || !height) return;
    // Create a fresh immutable bitmap with initial data instead of calling CopyFromMemory on a reused bitmap:
    // CopyFromMemory forces an internal Direct2D Flush if the GPU still references the bitmap from a prior frame,
    // which fails with D2DERR_POP_CALL_DID_NOT_MATCH_PUSH (0x88990013) whenever a clip or layer is open on the stack.
    auto format = D2D1::PixelFormat(DXGI_FORMAT_R8G8B8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED);
    ComPtr<ID2D1Bitmap1> bmp;
    if (FAILED(c->dc()->CreateBitmap(D2D1::SizeU(width, height), pixels, width * 4,
                                     D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_NONE, format), &bmp))) {
        return;
    }
    auto to = D2D1::RectF((float)x, (float)y, (float)(x + width), (float)(y + height));
    auto from = D2D1::RectF(0, 0, (float)width, (float)height);
    c->paint([&](ID2D1DeviceContext *dc, float opacity) {
        dc->SetTransform(Matrix::Identity());
        dc->DrawBitmap(bmp.Get(), &to, opacity, D2D1_INTERPOLATION_MODE_NEAREST_NEIGHBOR, &from, nullptr);
        dc->SetTransform(c->state().matrix);
    });
}
void D2DCanvasStrokePath(D2DCanvas *c, const D2DCanvasPath *path, const D2DCanvasPaint *paint, const D2DCanvasStroke *stroke) {
    auto style = c->style(*stroke);
    D2D1_ELLIPSE ellipse;
    D2D1_POINT_2F from, to;
    if (detectEllipse(*path, ellipse)) {
        D2D1_RECT_F over = D2D1::RectF(ellipse.point.x - ellipse.radiusX - (float)stroke->width, ellipse.point.y - ellipse.radiusY - (float)stroke->width,
                                       ellipse.point.x + ellipse.radiusX + (float)stroke->width, ellipse.point.y + ellipse.radiusY + (float)stroke->width);
        return c->paint([&](ID2D1DeviceContext *dc, float opacity) {
            dc->DrawEllipse(ellipse, c->brush(*paint, opacity, over).Get(), (float)stroke->width, style.Get());
        });
    }
    if (detectLine(*path, from, to)) {
        D2D1_RECT_F over = D2D1::RectF(std::min(from.x, to.x) - (float)stroke->width, std::min(from.y, to.y) - (float)stroke->width,
                                       std::max(from.x, to.x) + (float)stroke->width, std::max(from.y, to.y) + (float)stroke->width);
        return c->paint([&](ID2D1DeviceContext *dc, float opacity) {
            dc->DrawLine(from, to, c->brush(*paint, opacity, over).Get(), (float)stroke->width, style.Get());
        });
    }
    auto shape = c->geometry(*path);
    if (!shape) return;
    D2D1_RECT_F over = {};
    if (paint->kind == D2DCanvasConic) shape->GetBounds(nullptr, &over);
    c->paint([&](ID2D1DeviceContext *dc, float opacity) {
        dc->DrawGeometry(shape.Get(), c->brush(*paint, opacity, over).Get(), (float)stroke->width, style.Get());
    });
}

void D2DCanvasClipRect(D2DCanvas *c, double x, double y, double width, double height) {
    auto rect = D2D1::RectF((float)x, (float)y, (float)(x + std::max(0.0, width)), (float)(y + std::max(0.0, height)));
    if (c->isUpright()) {
        c->dc()->PushAxisAlignedClip(rect, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
        return c->pushed(Push::Rect);
    }
    const uint8_t verbs[] = {0, 1, 1, 1, 4};
    const double points[] = {x, y, x + width, y, x + width, y + height, x, y + height};
    D2DCanvasPath path = {verbs, 5, points, false};
    D2DCanvasClip(c, &path, false);
}
void D2DCanvasClip(D2DCanvas *c, const D2DCanvasPath *path, bool isAliased) {
    // Axis-aligned rectangular clips (including aliased `.clipped()`) do not need an offscreen layer.
    if (c->isUpright() && path->count == 5 && path->verbs[0] == D2DCanvasMove
        && path->verbs[1] == D2DCanvasLine && path->verbs[2] == D2DCanvasLine
        && path->verbs[3] == D2DCanvasLine && path->verbs[4] == D2DCanvasClose) {
        const double *p = path->points;
        if (p[1] == p[3] && p[2] == p[4] && p[5] == p[7] && p[6] == p[0] && p[4] >= p[0] && p[5] >= p[1]) {
            auto rect = D2D1::RectF((float)p[0], (float)p[1], (float)p[4], (float)p[5]);
            c->dc()->PushAxisAlignedClip(rect, isAliased ? D2D1_ANTIALIAS_MODE_ALIASED : D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
            return c->pushed(Push::Rect);
        }
    }
    auto shape = c->geometry(*path);
    if (!shape) return D2DCanvasClipRect(c, 0, 0, 0, 0);
    D2D1_RECT_F bounds;
    shape->GetBounds(nullptr, &bounds);
    if (!(bounds.right > bounds.left && bounds.bottom > bounds.top)) return D2DCanvasClipRect(c, 0, 0, 0, 0);
    c->pushLayer(D2D1::LayerParameters1(bounds, shape.Get(), isAliased ? D2D1_ANTIALIAS_MODE_ALIASED : D2D1_ANTIALIAS_MODE_PER_PRIMITIVE));
}

void D2DCanvasDrawText(D2DCanvas *c, void *given, double x, double y, const D2DCanvasPaint *paint, const D2DCanvasTextPart *parts, size_t count) {
    auto layout = (IDWriteTextLayout *)given;
    DWRITE_TEXT_METRICS size = {};
    if (paint->kind == D2DCanvasConic) layout->GetMetrics(&size);
    auto over = D2D1::RectF((float)x, (float)y, (float)x + size.width, (float)y + size.height);
    c->paint([&](ID2D1DeviceContext *dc, float opacity) {
        for (size_t i = 0; i < count; i++) {
            ComPtr<ID2D1Brush> brush;
            if (parts[i].paint.kind == D2DCanvasSolid) {
                ComPtr<ID2D1SolidColorBrush> plain;
                dc->CreateSolidColorBrush(color(parts[i].paint.color), D2D1::BrushProperties(opacity), &plain);
                brush = plain;
            } else brush = c->brush(parts[i].paint, opacity, over);
            layout->SetDrawingEffect(brush.Get(), {parts[i].location, parts[i].length});
        }
        dc->DrawTextLayout(point(x, y), layout, c->brush(*paint, opacity, over).Get(), D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
        // The layout outlives the device.
        for (size_t i = 0; i < count; i++) layout->SetDrawingEffect(nullptr, {parts[i].location, parts[i].length});
    });
}

void D2DCanvasDrawImage(D2DCanvas *c, D2DCanvasImage *image, const double *source, const double *place, int32_t interpolation, const double *tint, bool isAntialiased) {
    auto bitmap = c->native(image);
    if (!bitmap) return;
    auto from = source ? D2D1::RectF((float)source[0], (float)source[1], (float)(source[0] + source[2]), (float)(source[1] + source[3]))
                       : D2D1::RectF(0, 0, (float)image->width, (float)image->height);
    auto to = D2D1::RectF((float)place[0], (float)place[1], (float)(place[0] + place[2]), (float)(place[1] + place[3]));
    c->paint([&](ID2D1DeviceContext *dc, float opacity) {
        dc->SetAntialiasMode(isAntialiased && !tint ? D2D1_ANTIALIAS_MODE_PER_PRIMITIVE : D2D1_ANTIALIAS_MODE_ALIASED);
        if (tint) {
            D2DCanvasPaint paint = {};
            for (int i = 0; i < 4; i++) paint.color[i] = tint[i];
            dc->FillOpacityMask(bitmap, c->brush(paint, opacity, to).Get(), to, from);
        } else {
            auto mode = interpolation == 0 ? D2D1_INTERPOLATION_MODE_NEAREST_NEIGHBOR : interpolation == 1 ? D2D1_INTERPOLATION_MODE_LINEAR
                                                                                      : D2D1_INTERPOLATION_MODE_HIGH_QUALITY_CUBIC;
            dc->DrawBitmap(bitmap, &to, opacity, mode, &from, nullptr);
        }
        dc->SetAntialiasMode(D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
    });
}

// MARK: - Groups

void D2DCanvasBeginLayer(D2DCanvas *c, double opacity) {
    c->save();
    c->pushLayer(D2D1::LayerParameters1(D2D1::InfiniteRect(), nullptr, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE, D2D1::IdentityMatrix(),
                                        (float)std::clamp(opacity, 0.0, 1.0)));
    c->state().opacity = 1;
    c->state().blend = Normal;
}
void D2DCanvasEndLayer(D2DCanvas *c) { c->restore(); }

void D2DCanvasBeginApart(D2DCanvas *c) { c->beginApart(); }
void D2DCanvasEndBlend(D2DCanvas *c, int32_t mode, double opacity) {
    auto list = c->endApart();
    c->put(list.Get(), mode, opacity);
}

void D2DCanvasEndShadow(D2DCanvas *c, const D2DCanvasShadow *shadow, double opacity) {
    auto drawnList = c->endApart();
    if (!drawnList) return;
    // Flatten the command list into a bitmap on a clean context before feeding it to CLSID_D2D1Shadow and
    // drawing it over the canvas: replaying a command list that contains PushLayer directly inside an effect
    // graph (or twice in the same EndDraw batch) fails with D2DERR_LAYER_ALREADY_IN_USE (0x88990013).
    ComPtr<ID2D1Image> drawn = drawnList;
    float bx = 0, by = 0;
    D2D1_RECT_F localBounds = {};
    if (!shadow->isInverted && SUCCEEDED(c->dc()->GetImageLocalBounds(drawnList.Get(), &localBounds))
        && std::isfinite(localBounds.left) && std::isfinite(localBounds.top)
        && std::isfinite(localBounds.right) && std::isfinite(localBounds.bottom)) {
        float x0 = std::max(0.0f, std::floor(localBounds.left) - 2.0f);
        float y0 = std::max(0.0f, std::floor(localBounds.top) - 2.0f);
        float x1 = std::min((float)c->width, std::ceil(localBounds.right) + 2.0f);
        float y1 = std::min((float)c->height, std::ceil(localBounds.bottom) + 2.0f);
        UINT bw = x1 > x0 ? (UINT)(x1 - x0) : 0;
        UINT bh = y1 > y0 ? (UINT)(y1 - y0) : 0;
        if (bw > 0 && bh > 0) {
            auto format = D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED);
            ComPtr<ID2D1Bitmap1> baked;
            if (SUCCEEDED(c->dc()->CreateBitmap(D2D1::SizeU(bw, bh), nullptr, 0,
                                                D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_TARGET, format), &baked))) {
                State bakeState;
                bakeState.matrix = Matrix::Translation(-x0, -y0);
                if (c->open(baked.Get(), nullptr, bakeState)) {
                    c->dc()->Clear(D2D1::ColorF(0, 0, 0, 0));
                    c->dc()->DrawImage(drawnList.Get());
                    if (SUCCEEDED(c->close())) {
                        bx = x0;
                        by = y0;
                        drawn = baked;
                    }
                }
            }
        }
    }
    auto &m = c->state().matrix;
    ComPtr<ID2D1Image> caster = drawn, cast;
    if (shadow->isInverted) {
        const double opaque[4] = {0, 0, 0, 1};
        auto flood = c->effect(CLSID_D2D1Flood, nullptr), rest = c->effect(CLSID_D2D1Composite, nullptr);
        if (!flood || !rest) return;
        flood->SetValue(D2D1_FLOOD_PROP_COLOR, D2D1::Vector4F(0, 0, 0, (float)opaque[3]));
        rest->SetInputEffect(0, flood.Get());
        rest->SetInput(1, drawn.Get());
        rest->SetValue(D2D1_COMPOSITE_PROP_MODE, D2D1_COMPOSITE_MODE_DESTINATION_OUT);
        // The blur asks for an end.
        auto crop = c->effect(CLSID_D2D1Crop, nullptr);
        if (!crop) return;
        float room = (float)(shadow->blur * c->grown() * 2 + 64);
        crop->SetInputEffect(0, rest.Get());
        crop->SetValue(D2D1_CROP_PROP_RECT, D2D1::Vector4F(-room, -room, c->width + room, c->height + room));
        crop->GetOutput(&caster);
    }
    auto effect = c->effect(CLSID_D2D1Shadow, caster.Get()), moved = c->effect(CLSID_D2D12DAffineTransform, nullptr);
    if (!effect || !moved) return;
    effect->SetValue(D2D1_SHADOW_PROP_BLUR_STANDARD_DEVIATION, (float)(shadow->blur / 2 * c->grown()));
    effect->SetValue(D2D1_SHADOW_PROP_COLOR, D2D1::Vector4F((float)shadow->color[0], (float)shadow->color[1], (float)shadow->color[2], (float)shadow->color[3]));
    moved->SetInputEffect(0, effect.Get());
    moved->SetValue(D2D1_2DAFFINETRANSFORM_PROP_TRANSFORM_MATRIX,
                    Matrix::Translation(bx + (float)(shadow->offsetX * m._11 + shadow->offsetY * m._21),
                                        by + (float)(shadow->offsetX * m._12 + shadow->offsetY * m._22)));
    moved->GetOutput(&cast);
    ComPtr<ID2D1Image> placedDrawn = drawn;
    if (bx != 0 || by != 0) {
        auto shift = c->effect(CLSID_D2D12DAffineTransform, drawn.Get());
        if (shift) {
            shift->SetValue(D2D1_2DAFFINETRANSFORM_PROP_TRANSFORM_MATRIX, Matrix::Translation(bx, by));
            shift->GetOutput(&placedDrawn);
        }
    }
    int around = c->state().blend;
    if (shadow->isAlone) return c->put(cast.Get(), shadow->blend == Normal ? around : shadow->blend, opacity);
    if (!shadow->isAbove && shadow->blend == Normal && opacity >= 1 && around == Normal) {
        c->put(cast.Get(), Normal, 1);
        return c->put(placedDrawn.Get(), Normal, 1);
    }
    // Both are mixed first, and go as one.
    State plain;
    ComPtr<ID2D1Image> both;
    D2D1_BLEND_MODE mix;
    if (shadow->isAbove) {
        ComPtr<ID2D1Effect> mixed;
        if (mixing(shadow->blend, mix)) {
            mixed = c->effect(CLSID_D2D1Blend, nullptr);
            if (mixed) mixed->SetValue(D2D1_BLEND_PROP_MODE, mix);
        } else {
            mixed = c->effect(CLSID_D2D1Composite, nullptr);
            if (mixed) mixed->SetValue(D2D1_COMPOSITE_PROP_MODE, compositing(shadow->blend));
        }
        if (!mixed) return;
        mixed->SetInput(0, placedDrawn.Get());
        mixed->SetInput(1, cast.Get());
        mixed->GetOutput(&both);
    } else {
        auto mixed = c->effect(CLSID_D2D1Composite, nullptr);
        if (!mixed) return;
        mixed->SetInput(0, cast.Get());
        mixed->SetInput(1, placedDrawn.Get());
        mixed->GetOutput(&both);
    }
    c->put(both.Get(), around, opacity);
}

void D2DCanvasEndBlur(D2DCanvas *c, double radius) {
    auto list = c->endApart();
    auto blur = c->effect(CLSID_D2D1GaussianBlur, list.Get());
    if (!blur) return;
    blur->SetValue(D2D1_GAUSSIANBLUR_PROP_STANDARD_DEVIATION, (float)(std::max(0.0, radius) * c->grown()));
    blur->SetValue(D2D1_GAUSSIANBLUR_PROP_OPTIMIZATION, D2D1_GAUSSIANBLUR_OPTIMIZATION_BALANCED);
    ComPtr<ID2D1Image> result;
    blur->GetOutput(&result);
    c->put(result.Get(), c->state().blend, c->state().opacity);
}

void D2DCanvasEndColorMatrix(D2DCanvas *c, const double *rows) {
    auto list = c->endApart();
    auto change = c->effect(CLSID_D2D1ColorMatrix, list.Get());
    if (!change) return;
    D2D1_MATRIX_5X4_F matrix;
    for (int from = 0; from < 5; from++) for (int to = 0; to < 4; to++) matrix.m[from][to] = (float)rows[to * 5 + from];
    change->SetValue(D2D1_COLORMATRIX_PROP_COLOR_MATRIX, matrix);
    change->SetValue(D2D1_COLORMATRIX_PROP_CLAMP_OUTPUT, TRUE);
    ComPtr<ID2D1Image> result;
    change->GetOutput(&result);
    c->put(result.Get(), c->state().blend, c->state().opacity);
}

void D2DCanvasEndThreshold(D2DCanvas *c, double low, double high, const double *given) {
    auto list = c->endApart();
    auto table = c->effect(CLSID_D2D1DiscreteTransfer, list.Get()), change = c->effect(CLSID_D2D1ColorMatrix, nullptr);
    if (!table || !change) return;
    std::vector<float> steps(256);
    for (int i = 0; i < 256; i++) steps[i] = i / 255.0 >= low && i / 255.0 <= high ? 1.0f : 0.0f;
    table->SetValue(D2D1_DISCRETETRANSFER_PROP_ALPHA_TABLE, D2D1_PROPERTY_TYPE_BLOB, (const BYTE *)steps.data(), (UINT32)(steps.size() * 4));
    D2D1_MATRIX_5X4_F matrix = {};
    for (int i = 0; i < 3; i++) matrix.m[4][i] = (float)given[i];
    matrix.m[3][3] = (float)given[3];
    change->SetInputEffect(0, table.Get());
    change->SetValue(D2D1_COLORMATRIX_PROP_COLOR_MATRIX, matrix);
    ComPtr<ID2D1Image> result;
    change->GetOutput(&result);
    c->put(result.Get(), c->state().blend, c->state().opacity);
}

void D2DCanvasEndProjection(D2DCanvas *c, const double *v, double x, double y) {
    auto list = c->endApart();
    auto turn = c->effect(CLSID_D2D13DTransform, list.Get());
    if (!turn) return;
    // From pixels to the points from the corner, projected, and back to pixels.
    Matrix there = Matrix::Translation((float)x, (float)y) * c->state().matrix, back = there;
    if (!back.Invert()) return;
    auto flat = [](const Matrix &m) { return D2D1::Matrix4x4F(m._11, m._12, 0, 0, m._21, m._22, 0, 0, 0, 0, 1, 0, m._31, m._32, 0, 1); };
    auto middle = D2D1::Matrix4x4F((float)v[0], (float)v[1], 0, (float)v[6], (float)v[2], (float)v[3], 0, (float)v[7], 0, 0, 1, 0,
                                   (float)v[4], (float)v[5], 0, (float)v[8]);
    D2D1_MATRIX_4X4_F whole = flat(back) * middle * flat(there);
    turn->SetValue(D2D1_3DTRANSFORM_PROP_TRANSFORM_MATRIX, whole);
    turn->SetValue(D2D1_3DTRANSFORM_PROP_INTERPOLATION_MODE, D2D1_3DTRANSFORM_INTERPOLATION_MODE_LINEAR);
    ComPtr<ID2D1Image> result;
    turn->GetOutput(&result);
    c->put(result.Get(), c->state().blend, c->state().opacity);
}

void D2DCanvasBeginMask(D2DCanvas *c) { c->beginApart(true); }
void D2DCanvasClipToMask(D2DCanvas *c, double x, double y, double width, double height) {
    auto list = c->endApart();
    ComPtr<ID2D1ImageBrush> brush;
    auto rect = D2D1::RectF((float)x, (float)y, (float)(x + width), (float)(y + height));
    c->dc()->CreateImageBrush(list.Get(), D2D1::ImageBrushProperties(D2D1::RectF(0, 0, (float)width, (float)height)),
                              D2D1::BrushProperties(1, Matrix::Translation((float)x, (float)y)), &brush);
    if (!brush) return D2DCanvasClipRect(c, 0, 0, 0, 0);
    // The mask ends at its bounds, which the layer alone does not see to.
    D2DCanvasClipRect(c, x, y, width, height);
    c->pushLayer(D2D1::LayerParameters1(rect, nullptr, D2D1_ANTIALIAS_MODE_PER_PRIMITIVE, D2D1::IdentityMatrix(), 1, brush.Get()));
}
#endif
