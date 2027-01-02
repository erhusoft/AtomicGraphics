import Foundation
#if canImport(AppKit)
import class AppKit.NSBitmapImageRep
import class AppKit.NSColor
import class AppKit.NSFont
import class AppKit.NSGraphicsContext
import struct CoreGraphics.CGPoint
#endif

public final class SoftwarePixelBufferRenderTarget: D2DRenderTargetBackend, @unchecked Sendable {
    public private(set) var width: Int
    public private(set) var height: Int
    public private(set) var pixels: [UInt32]
    public private(set) var isDrawing: Bool = false
    /// The clip in effect: the rectangle bounds (their overlap), and the polygon clips that must all contain a pixel.
    private struct ClipState {
        var bounds: CGRect?
        var polygonClips: [[[CGPoint]]] = []
    }
    /// Clip states in effect before each push, restored by `popClip`.
    private var clipStack: [ClipState] = []
    private var clip = ClipState()
    /// Each open blur layer: the pixels that were drawn before its `beginBlur`, and its radius.
    private var blurStack: [(saved: [UInt32], radius: Double)] = []
    /// Each open blend layer: the pixels drawn before its `beginBlendLayer`, and its blend mode.
    private var blendStack: [(saved: [UInt32], mode: DrawingBlendMode)] = []
    /// The translations in effect, the latest last, and their sum in points: where what is drawn is moved to.
    private var translationStack: [CGPoint] = []
    private var offsetX = 0.0
    private var offsetY = 0.0
    /// Each open group of opacity: the pixels drawn before it began, and its opacity.
    private var opacityStack: [(saved: [UInt32], opacity: Double)] = []
    /// Current effective antialias and font smoothing state.
    private var antialiasState: CGContext.AntialiasState = .default

    public func setAntialiasState(_ state: CGContext.AntialiasState) {
        antialiasState = state
    }

    public func drawImage(_ command: CGContext.ImageDrawCommand) {
        guard isDrawing, scale.isFinite, scale > 0 else { return }
        let pw = command.pixelWidth
        let ph = command.pixelHeight
        let rect = command.rect
        guard pw > 0, ph > 0, rect.width > 0, rect.height > 0, command.rgba.count >= pw * ph * 4 else { return }

        // Compose command.transform with target translation (offsetX, offsetY) and scale:
        // p_dev = (command.transform(p_user) + offset) * scale.
        let m = command.transform
        let a = m.a * scale
        let b = m.b * scale
        let c = m.c * scale
        let d = m.d * scale
        let tx = (m.tx + offsetX) * scale
        let ty = (m.ty + offsetY) * scale

        let det = a * d - b * c
        guard abs(det) > 1e-12 else { return }
        let invDet = 1.0 / det
        let ia = d * invDet
        let ib = -b * invDet
        let ic = -c * invDet
        let id = a * invDet

        func toDevice(_ p: CGPoint) -> CGPoint {
            CGPoint(x: a * p.x + c * p.y + tx, y: b * p.x + d * p.y + ty)
        }
        let corners = [
            toDevice(CGPoint(x: rect.minX, y: rect.minY)),
            toDevice(CGPoint(x: rect.maxX, y: rect.minY)),
            toDevice(CGPoint(x: rect.maxX, y: rect.maxY)),
            toDevice(CGPoint(x: rect.minX, y: rect.maxY)),
        ]
        guard corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return }

        let minX = max(0, Int(floor(corners.map(\.x).min() ?? 0)))
        let maxX = min(width, Int(ceil(corners.map(\.x).max() ?? 0)))
        let minY = max(0, Int(floor(corners.map(\.y).min() ?? 0)))
        let maxY = min(height, Int(ceil(corners.map(\.y).max() ?? 0)))
        guard minX < maxX, minY < maxY else { return }

        let nearest = command.interpolationQuality == .none
        let invW = 1.0 / rect.width
        let invH = 1.0 / rect.height
        let alpha = command.alpha
        let rgba = command.rgba

        rgba.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for y in minY..<maxY {
                let dy = Double(y) + 0.5 - ty
                for x in minX..<maxX {
                    let dx = Double(x) + 0.5 - tx
                    let lx = ia * dx + ic * dy
                    let ly = ib * dx + id * dy
                    let u = (lx - rect.minX) * invW
                    let v = (ly - rect.minY) * invH
                    guard u >= 0.0, u < 1.0, v >= 0.0, v < 1.0 else { continue }

                    if nearest {
                        let sx = min(pw - 1, max(0, Int(floor(u * Double(pw)))))
                        let sy = min(ph - 1, max(0, Int(floor(v * Double(ph)))))
                        let idx = (sy * pw + sx) * 4
                        let r = Double(base[idx]) / 255.0
                        let g = Double(base[idx + 1]) / 255.0
                        let bC = Double(base[idx + 2]) / 255.0
                        let aC = Double(base[idx + 3]) / 255.0
                        if aC > 0 {
                            blendPixel(x: x, y: y, srcColor: CGColor(red: r, green: g, blue: bC, alpha: aC), srcAlpha: alpha)
                        }
                    } else {
                        let fx = u * Double(pw) - 0.5
                        let fy = v * Double(ph) - 0.5
                        let x0Raw = Int(floor(fx))
                        let y0Raw = Int(floor(fy))
                        let wx = fx - Double(x0Raw)
                        let wy = fy - Double(y0Raw)
                        let x0 = min(pw - 1, max(0, x0Raw))
                        let x1 = min(pw - 1, max(0, x0Raw + 1))
                        let y0 = min(ph - 1, max(0, y0Raw))
                        let y1 = min(ph - 1, max(0, y0Raw + 1))

                        let w00 = (1.0 - wx) * (1.0 - wy)
                        let w10 = wx * (1.0 - wy)
                        let w01 = (1.0 - wx) * wy
                        let w11 = wx * wy

                        let i00 = (y0 * pw + x0) * 4
                        let i10 = (y0 * pw + x1) * 4
                        let i01 = (y1 * pw + x0) * 4
                        let i11 = (y1 * pw + x1) * 4

                        let a00 = Double(base[i00 + 3]) / 255.0
                        let a10 = Double(base[i10 + 3]) / 255.0
                        let a01 = Double(base[i01 + 3]) / 255.0
                        let a11 = Double(base[i11 + 3]) / 255.0
                        let aSum = a00 * w00 + a10 * w10 + a01 * w01 + a11 * w11
                        guard aSum > 0.0005 else { continue }

                        let pr = (Double(base[i00]) * a00 * w00 + Double(base[i10]) * a10 * w10
                                + Double(base[i01]) * a01 * w01 + Double(base[i11]) * a11 * w11) / (255.0 * aSum)
                        let pg = (Double(base[i00 + 1]) * a00 * w00 + Double(base[i10 + 1]) * a10 * w10
                                + Double(base[i01 + 1]) * a01 * w01 + Double(base[i11 + 1]) * a11 * w11) / (255.0 * aSum)
                        let pb = (Double(base[i00 + 2]) * a00 * w00 + Double(base[i10 + 2]) * a10 * w10
                                + Double(base[i01 + 2]) * a01 * w01 + Double(base[i11 + 2]) * a11 * w11) / (255.0 * aSum)
                        blendPixel(x: x, y: y, srcColor: CGColor(red: pr, green: pg, blue: pb, alpha: aSum), srcAlpha: alpha)
                    }
                }
            }
        }
    }

    /// Where a point of the drawing lands on the buffer: moved by the translations in effect, and scaled.
    @inline(__always) private func device(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x + offsetX) * scale, y: (point.y + offsetY) * scale)
    }

    /// Where a rectangle of the drawing lands on the buffer, as `device(_:)` moves its points.
    @inline(__always) private func device(_ rect: CGRect) -> CGRect {
        if scale == 1.0 && offsetX == 0 && offsetY == 0 { return rect }
        return CGRect(x: (rect.origin.x + offsetX) * scale, y: (rect.origin.y + offsetY) * scale,
                      width: rect.size.width * scale, height: rect.size.height * scale)
    }

    /// The overlap of two rectangles; empty when they do not overlap.
    private static func intersection(_ a: CGRect, _ b: CGRect) -> CGRect {
        let minX = max(a.minX, b.minX)
        let minY = max(a.minY, b.minY)
        let maxX = min(a.maxX, b.maxX)
        let maxY = min(a.maxY, b.maxY)
        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }

    private static func contains(_ rect: CGRect, x: Double, y: Double) -> Bool {
        x >= rect.minX && x < rect.maxX && y >= rect.minY && y < rect.maxY
    }

    /// Whether (x, y) lies inside the polygons, by counting crossings of every edge (even-odd rule).
    private static func containsEvenOdd(_ polygons: [[CGPoint]], x: Double, y: Double) -> Bool {
        var inside = false
        for polygon in polygons where polygon.count > 1 {
            var previous = polygon[polygon.count - 1]
            for current in polygon {
                if (current.y > y) != (previous.y > y) {
                    let crossingX = previous.x + (y - previous.y) / (current.y - previous.y) * (current.x - previous.x)
                    if x < crossingX { inside.toggle() }
                }
                previous = current
            }
        }
        return inside
    }

    /// Ratio of device pixels to drawing units (e.g. 2.0 on Retina). Commands are authored in points.
    public var scale: Double = 1.0
    public var size: CGSize {
        CGSize(width: Double(width), height: Double(height))
    }

    public init(width: Int, height: Int) {
        self.width = max(1, width)
        self.height = max(1, height)
        self.pixels = [UInt32](repeating: 0xFFFFFFFF, count: self.width * self.height)
    }

    public convenience init(size: CGSize) {
        self.init(width: Int(size.width), height: Int(size.height))
    }

    public func beginDraw() {
        isDrawing = true
        clipStack.removeAll()
        clip = ClipState()
        translationStack.removeAll()
        offsetX = 0
        offsetY = 0
        opacityStack.removeAll()
        antialiasState = .default
    }

    public func endDraw() -> Bool {
        isDrawing = false
        return true
    }

    public func clear(color: CGColor) {
        let pixel = packPixel(color)
        pixels.withUnsafeMutableBufferPointer { buf in
            if let base = buf.baseAddress {
                base.update(repeating: pixel, count: buf.count)
            }
        }
    }

    public func resize(size: CGSize) {
        let newW = max(1, Int(size.width))
        let newH = max(1, Int(size.height))
        if newW != width || newH != height {
            self.width = newW
            self.height = newH
            self.pixels = [UInt32](repeating: 0xFFFFFFFF, count: newW * newH)
        }
    }

    public func execute(commands: [CGContext.DrawingCommand]) {
        guard isDrawing else { return }
        let s = scale
        @inline(__always) func sr(_ r: CGRect) -> CGRect { device(r) }
        @inline(__always) func sp(_ p: CGPoint) -> CGPoint { device(p) }
        for cmd in commands {
            switch cmd {
            case .fillRect(let rect, let color, let alpha):
                fillRect(sr(rect), color: color, alpha: alpha)
            case .strokeRect(let rect, let color, let lineWidth, let alpha):
                strokeRect(sr(rect), color: color, lineWidth: lineWidth * s, alpha: alpha)
            case .fillRoundedRect(let rect, let rx, let ry, let color, let alpha):
                fillRoundedRect(sr(rect), rx: rx * s, ry: ry * s, color: color, alpha: alpha)
            case .pushClip(let rect):
                clipStack.append(clip)
                let scaled = sr(rect)
                clip.bounds = clip.bounds.map { Self.intersection($0, scaled) } ?? scaled
            case .pushClipPolygons(let polygons):
                clipStack.append(clip)
                clip.polygonClips.append(polygons.map { $0.map { sp($0) } })
            case .popClip:
                clip = clipStack.popLast() ?? ClipState()
            case .beginBlur(let radius):
                blurStack.append((saved: pixels, radius: radius * s))
                pixels = [UInt32](repeating: 0, count: width * height)
            case .endBlur:
                guard let frame = blurStack.popLast() else { break }
                let layer = pixels
                pixels = frame.saved
                compositeBlurred(layer, radius: frame.radius)
            case .beginBlendLayer(let mode):
                blendStack.append((saved: pixels, mode: mode))
                pixels = [UInt32](repeating: 0, count: width * height)
            case .endBlendLayer:
                guard let frame = blendStack.popLast() else { break }
                let layer = pixels
                pixels = frame.saved
                compositeBlended(layer, mode: frame.mode)
            case .fillLinearGradient(let rect, let start, let end, let stops, let alpha):
                fillLinearGradient(sr(rect), start: sp(start), end: sp(end), stops: stops, alpha: alpha)
            case .strokeLinearGradient(let polygons, let lineWidth, let start, let end, let stops, let alpha):
                let from = sp(start)
                let axisX = sp(end).x - from.x
                let axisY = sp(end).y - from.y
                let axisLength2 = axisX * axisX + axisY * axisY
                strokeBand(polygons.map { $0.map { sp($0) } }, lineWidth: lineWidth * s, stops: stops, alpha: alpha) { px, py in
                    axisLength2 > 0 ? ((px - from.x) * axisX + (py - from.y) * axisY) / axisLength2 : 0
                }
            case .strokeAngularGradient(let polygons, let lineWidth, let center, let startAngle, let endAngle, let stops, let alpha):
                let centre = sp(center)
                let span = endAngle - startAngle
                strokeBand(polygons.map { $0.map { sp($0) } }, lineWidth: lineWidth * s, stops: stops, alpha: alpha) { px, py in
                    Self.angularPosition(px, py, centre: centre, startAngle: startAngle, span: span)
                }
            case .strokeEllipticalGradient(let polygons, let lineWidth, let rect, let center, let startFraction, let endFraction, let stops, let alpha):
                let centre = sp(center)
                let size = sr(rect).size
                let span = endFraction - startFraction
                strokeBand(polygons.map { $0.map { sp($0) } }, lineWidth: lineWidth * s, stops: stops, alpha: alpha) { px, py in
                    Self.ellipticalPosition(px, py, centre: centre, size: size, startFraction: startFraction, span: span)
                }
            case .strokeRadialGradient(let polygons, let lineWidth, let center, let startRadius, let endRadius, let stops, let alpha):
                let centre = sp(center)
                let span = (endRadius - startRadius) * s
                let inner = startRadius * s
                strokeBand(polygons.map { $0.map { sp($0) } }, lineWidth: lineWidth * s, stops: stops, alpha: alpha) { px, py in
                    let distance = ((px - centre.x) * (px - centre.x) + (py - centre.y) * (py - centre.y)).squareRoot()
                    return span > 0 ? (distance - inner) / span : (distance >= inner + span ? 1 : 0)
                }
            case .fillAngularGradient(let rect, let center, let startAngle, let endAngle, let stops, let alpha):
                let centre = sp(center)
                let rectPixels = sr(rect)
                let span = endAngle - startAngle
                fillGradient(rectPixels, stops: stops, alpha: alpha) { px, py in
                    Self.angularPosition(px, py, centre: centre, startAngle: startAngle, span: span)
                }
            case .fillEllipticalGradient(let rect, let center, let startFraction, let endFraction, let stops, let alpha):
                let centre = sp(center)
                let rectPixels = sr(rect)
                let span = endFraction - startFraction
                fillGradient(rectPixels, stops: stops, alpha: alpha) { px, py in
                    Self.ellipticalPosition(px, py, centre: centre, size: rectPixels.size, startFraction: startFraction, span: span)
                }
            case .fillRadialGradient(let rect, let center, let startRadius, let endRadius, let stops, let alpha):
                fillRadialGradient(
                    sr(rect), center: sp(center), startRadius: startRadius * s, endRadius: endRadius * s,
                    stops: stops, alpha: alpha
                )
            case .fillEllipse(let rect, let color, let alpha):
                fillEllipse(sr(rect), color: color, alpha: alpha)
            case .strokeEllipse(let rect, let color, let lineWidth, let alpha):
                strokeEllipse(sr(rect), color: color, lineWidth: lineWidth * s, alpha: alpha)
            case .fillPath(let path, let color, let alpha):
                fillPath(path, color: color, alpha: alpha, evenOdd: path.fillRule == .evenOdd)
            case .strokePath(let path, let color, let lineWidth, let alpha):
                strokePath(path, color: color, lineWidth: lineWidth * s, alpha: alpha)
            case .drawText(let text, let frame, let fontName, let fontSize, let color):
                drawSimpleText(text, frame: sr(frame), fontName: fontName, fontSize: fontSize, color: color)
            }
        }
    }

    @inline(__always)
    private func packPixel(_ color: CGColor, alpha: Double = 1.0) -> UInt32 {
        let a = UInt32(max(0, min(255, (color.alpha * alpha) * 255.0)))
        let r = UInt32(max(0, min(255, color.red * 255.0)))
        let g = UInt32(max(0, min(255, color.green * 255.0)))
        let b = UInt32(max(0, min(255, color.blue * 255.0)))
        return (a << 24) | (r << 16) | (g << 8) | b
    }

    @inline(__always)
    public func setPixel(x: Int, y: Int, color: UInt32) {
        guard x >= 0 && x < width && y >= 0 && y < height else { return }
        pixels[y * width + x] = color
    }

    @inline(__always)
    public func blendPixel(x: Int, y: Int, srcColor: CGColor, srcAlpha: Double) {
        guard x >= 0 && x < width && y >= 0 && y < height else { return }
        let px = Double(x) + 0.5
        let py = Double(y) + 0.5
        if let bounds = clip.bounds, !Self.contains(bounds, x: px, y: py) { return }
        for polygons in clip.polygonClips where !Self.containsEvenOdd(polygons, x: px, y: py) { return }
        let effAlpha = max(0.0, min(1.0, srcColor.alpha * srcAlpha))
        if effAlpha >= 0.999 {
            pixels[y * width + x] = packPixel(srcColor, alpha: 1.0)
            return
        }
        if effAlpha <= 0.001 { return }

        let dst = pixels[y * width + x]
        let dstB = Double(dst & 0xFF)
        let dstG = Double((dst >> 8) & 0xFF)
        let dstR = Double((dst >> 16) & 0xFF)
        let dstA = Double((dst >> 24) & 0xFF) / 255.0

        let srcR = srcColor.red * 255.0
        let srcG = srcColor.green * 255.0
        let srcB = srcColor.blue * 255.0

        // Source-over with the colors as they are: the backdrop counts as much as it is covered.
        let outA = effAlpha + dstA * (1.0 - effAlpha)
        guard outA > 0.0005 else {
            pixels[y * width + x] = 0
            return
        }
        let outR = (srcR * effAlpha + dstR * dstA * (1.0 - effAlpha)) / outA
        let outG = (srcG * effAlpha + dstG * dstA * (1.0 - effAlpha)) / outA
        let outB = (srcB * effAlpha + dstB * dstA * (1.0 - effAlpha)) / outA

        let rI = UInt32(max(0, min(255, outR)))
        let gI = UInt32(max(0, min(255, outG)))
        let bI = UInt32(max(0, min(255, outB)))
        let aI = UInt32(max(0, min(255, outA * 255.0)))

        pixels[y * width + x] = (aI << 24) | (rI << 16) | (gI << 8) | bI
    }

    /// Blurs a transparent-background layer and composites it over the current pixels (source over).
    ///
    /// The blur is three separable box passes, which approximates a Gaussian. The box half-width is the radius rounded
    /// to a whole pixel (at least one). A zero radius composites the layer unchanged. Colours are blurred premultiplied
    /// by their alpha, so transparent pixels do not darken the edges.
    private func compositeBlurred(_ layer: [UInt32], radius: Double) {
        let count = width * height
        var premultipliedAlpha = [Double](repeating: 0, count: count)
        var premultipliedRed = [Double](repeating: 0, count: count)
        var premultipliedGreen = [Double](repeating: 0, count: count)
        var premultipliedBlue = [Double](repeating: 0, count: count)
        for index in 0..<count {
            let pixel = layer[index]
            let alpha = Double((pixel >> 24) & 0xFF) / 255.0
            premultipliedAlpha[index] = alpha
            premultipliedRed[index] = Double((pixel >> 16) & 0xFF) / 255.0 * alpha
            premultipliedGreen[index] = Double((pixel >> 8) & 0xFF) / 255.0 * alpha
            premultipliedBlue[index] = Double(pixel & 0xFF) / 255.0 * alpha
        }

        let half = radius > 0 ? max(1, Int(radius.rounded())) : 0
        if half > 0 {
            for channel in [0, 1, 2, 3] {
                switch channel {
                case 0: Self.boxBlur(&premultipliedAlpha, width: width, height: height, half: half)
                case 1: Self.boxBlur(&premultipliedRed, width: width, height: height, half: half)
                case 2: Self.boxBlur(&premultipliedGreen, width: width, height: height, half: half)
                default: Self.boxBlur(&premultipliedBlue, width: width, height: height, half: half)
                }
            }
        }

        for index in 0..<count {
            let alpha = min(1, max(0, premultipliedAlpha[index]))
            guard alpha > 0.0005, clipAllows(x: index % width, y: index / width) else { continue }
            let srcRed = min(1, max(0, premultipliedRed[index] / premultipliedAlpha[index]))
            let srcGreen = min(1, max(0, premultipliedGreen[index] / premultipliedAlpha[index]))
            let srcBlue = min(1, max(0, premultipliedBlue[index] / premultipliedAlpha[index]))

            let dst = pixels[index]
            let dstAlpha = Double((dst >> 24) & 0xFF) / 255.0
            let dstRed = Double((dst >> 16) & 0xFF)
            let dstGreen = Double((dst >> 8) & 0xFF)
            let dstBlue = Double(dst & 0xFF)

            let outAlpha = alpha + dstAlpha * (1 - alpha)
            guard outAlpha > 0.0005 else { continue }
            let outRed = (srcRed * 255 * alpha + dstRed * dstAlpha * (1 - alpha)) / outAlpha
            let outGreen = (srcGreen * 255 * alpha + dstGreen * dstAlpha * (1 - alpha)) / outAlpha
            let outBlue = (srcBlue * 255 * alpha + dstBlue * dstAlpha * (1 - alpha)) / outAlpha

            let aI = UInt32(max(0, min(255, outAlpha * 255)))
            let rI = UInt32(max(0, min(255, outRed)))
            let gI = UInt32(max(0, min(255, outGreen)))
            let bI = UInt32(max(0, min(255, outBlue)))
            pixels[index] = (aI << 24) | (rI << 16) | (gI << 8) | bI
        }
    }

    /// Whether the active clip lets a pixel be painted. Layers are composited under the clip active when they end, so a
    /// blurred or blended layer does not spread past it.
    private func clipAllows(x: Int, y: Int) -> Bool {
        let px = Double(x) + 0.5
        let py = Double(y) + 0.5
        if let bounds = clip.bounds, !Self.contains(bounds, x: px, y: py) { return false }
        for polygons in clip.polygonClips where !Self.containsEvenOdd(polygons, x: px, y: py) { return false }
        return true
    }

    /// Composites a layer over the current pixels with a blend mode, per the W3C compositing spec. Pixels are
    /// non-premultiplied ARGB; the Porter-Duff and additive modes work on premultiplied channels.
    private func compositeBlended(_ layer: [UInt32], mode: DrawingBlendMode) {
        for index in 0..<(width * height) {
            let src = layer[index]
            let alphaS = Double((src >> 24) & 0xFF) / 255.0
            guard alphaS > 0.0005, clipAllows(x: index % width, y: index / width) else { continue }
            let srcRGB = (
                Double((src >> 16) & 0xFF) / 255.0,
                Double((src >> 8) & 0xFF) / 255.0,
                Double(src & 0xFF) / 255.0
            )

            let dst = pixels[index]
            let alphaB = Double((dst >> 24) & 0xFF) / 255.0
            let dstRGB = (
                Double((dst >> 16) & 0xFF) / 255.0,
                Double((dst >> 8) & 0xFF) / 255.0,
                Double(dst & 0xFF) / 255.0
            )

            var outAlpha: Double
            var outRGB: (Double, Double, Double)
            switch mode {
            case .sourceAtop, .destinationOver, .destinationOut, .plusLighter, .plusDarker:
                // Premultiplied channels: source colour times its alpha, and backdrop colour times its alpha.
                let sP = (srcRGB.0 * alphaS, srcRGB.1 * alphaS, srcRGB.2 * alphaS)
                let bP = (dstRGB.0 * alphaB, dstRGB.1 * alphaB, dstRGB.2 * alphaB)
                let channel: (Double, Double) -> Double
                switch mode {
                case .sourceAtop:
                    outAlpha = alphaB
                    channel = { s, b in s * alphaB + b * (1 - alphaS) }
                case .destinationOver:
                    outAlpha = alphaB + alphaS * (1 - alphaB)
                    channel = { s, b in b + s * (1 - alphaB) }
                case .destinationOut:
                    outAlpha = alphaB * (1 - alphaS)
                    channel = { _, b in b * (1 - alphaS) }
                case .plusLighter:
                    outAlpha = min(1, alphaS + alphaB)
                    channel = { s, b in min(1, s + b) }
                default:
                    outAlpha = max(0, alphaS + alphaB - 1)
                    channel = { s, b in max(0, s + b - 1) }
                }
                guard outAlpha > 0 else { pixels[index] = 0; continue }
                outRGB = (
                    min(1, max(0, channel(sP.0, bP.0) / outAlpha)),
                    min(1, max(0, channel(sP.1, bP.1) / outAlpha)),
                    min(1, max(0, channel(sP.2, bP.2) / outAlpha))
                )
            default:
                outAlpha = alphaS + alphaB - alphaS * alphaB
                guard outAlpha > 0 else { continue }
                let blended: (Double, Double, Double)
                switch mode {
                case .hue, .saturation, .color, .luminosity:
                    blended = BlendFormulas.nonSeparable(mode, backdrop: dstRGB, source: srcRGB)
                default:
                    blended = (
                        BlendFormulas.separable(mode, backdrop: dstRGB.0, source: srcRGB.0),
                        BlendFormulas.separable(mode, backdrop: dstRGB.1, source: srcRGB.1),
                        BlendFormulas.separable(mode, backdrop: dstRGB.2, source: srcRGB.2)
                    )
                }
                let weightS = alphaS / outAlpha
                func mix(_ cb: Double, _ cs: Double, _ b: Double) -> Double {
                    let value = (1 - weightS) * cb + weightS * ((1 - alphaB) * cs + alphaB * b)
                    return min(1, max(0, value))
                }
                outRGB = (
                    mix(dstRGB.0, srcRGB.0, blended.0),
                    mix(dstRGB.1, srcRGB.1, blended.1),
                    mix(dstRGB.2, srcRGB.2, blended.2)
                )
            }

            let aI = UInt32(max(0, min(255, outAlpha * 255)))
            let rI = UInt32(max(0, min(255, outRGB.0 * 255)))
            let gI = UInt32(max(0, min(255, outRGB.1 * 255)))
            let bI = UInt32(max(0, min(255, outRGB.2 * 255)))
            pixels[index] = (aI << 24) | (rI << 16) | (gI << 8) | bI
        }
    }

    public func pushTranslation(dx: Double, dy: Double) {
        translationStack.append(CGPoint(x: offsetX, y: offsetY))
        offsetX += dx
        offsetY += dy
    }

    public func popTranslation() {
        guard let previous = translationStack.popLast() else { return }
        offsetX = previous.x
        offsetY = previous.y
    }

    /// Keeps what is drawn from now on inside `rect`, until `popClip()`, as the clip command of a context does.
    public func pushClip(rect: CGRect) {
        clipStack.append(clip)
        let moved = device(rect)
        clip.bounds = clip.bounds.map { Self.intersection($0, moved) } ?? moved
    }

    public func popClip() {
        clip = clipStack.popLast() ?? ClipState()
    }

    /// What is drawn goes to a layer of its own, which is put over what was there, all of it with the same opacity,
    /// when the group ends.
    public func pushOpacity(_ opacity: Double) {
        opacityStack.append((saved: pixels, opacity: opacity))
        pixels = [UInt32](repeating: 0, count: width * height)
    }

    public func popOpacity() {
        guard let frame = opacityStack.popLast() else { return }
        let layer = pixels
        pixels = frame.saved
        // The layer over what was there, as in the normal blend, with each pixel as translucent as the group.
        var scaled = layer
        if frame.opacity < 1.0 {
            let factor = max(0, frame.opacity)
            for index in scaled.indices {
                let alpha = UInt32((Double((scaled[index] >> 24) & 0xFF) * factor).rounded())
                scaled[index] = (alpha << 24) | (scaled[index] & 0x00FF_FFFF)
            }
        }
        compositeBlended(scaled, mode: .normal)
    }

    /// One separable box blur of `values` in place: a horizontal then a vertical pass, with the outside counted as zero.
    /// Three of these approximate a Gaussian.
    private static func boxBlur(_ values: inout [Double], width: Int, height: Int, half: Int) {
        let window = Double(2 * half + 1)
        var horizontal = [Double](repeating: 0, count: values.count)
        for y in 0..<height {
            for x in 0..<width {
                var sum = 0.0
                for offset in -half...half where x + offset >= 0 && x + offset < width {
                    sum += values[y * width + x + offset]
                }
                horizontal[y * width + x] = sum / window
            }
        }
        var vertical = [Double](repeating: 0, count: values.count)
        for y in 0..<height {
            for x in 0..<width {
                var sum = 0.0
                for offset in -half...half where y + offset >= 0 && y + offset < height {
                    sum += horizontal[(y + offset) * width + x]
                }
                vertical[y * width + x] = sum / window
            }
        }
        values = vertical
    }

    /// Paints the pixels within half of `lineWidth` of any polygon edge. `parameterAt` maps a pixel centre to the
    /// gradient position (clamped to 0...1 here) and the colour is the gradient at that position.
    private func strokeBand(
        _ polygons: [[CGPoint]],
        lineWidth: Double,
        stops: [CGGradientStop],
        alpha: Double,
        parameterAt: (Double, Double) -> Double
    ) {
        let half = lineWidth / 2
        let points = polygons.flatMap { $0 }
        guard let first = points.first, !stops.isEmpty else { return }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        let x0 = max(0, Int((minX - half).rounded(.down)))
        let x1 = min(width, Int((maxX + half).rounded(.up)) + 1)
        let y0 = max(0, Int((minY - half).rounded(.down)))
        let y1 = min(height, Int((maxY + half).rounded(.up)) + 1)
        guard x0 < x1 && y0 < y1 else { return }

        for y in y0..<y1 {
            for x in x0..<x1 {
                let px = Double(x) + 0.5
                let py = Double(y) + 0.5
                var nearest = Double.greatestFiniteMagnitude
                for polygon in polygons where polygon.count > 1 {
                    for index in 0..<(polygon.count - 1) {
                        nearest = min(nearest, Self.distanceToSegment(px, py, polygon[index], polygon[index + 1]))
                    }
                }
                guard nearest <= half else { continue }
                let t = parameterAt(px, py)
                blendPixel(x: x, y: y, srcColor: Self.gradientColor(stops, at: min(max(t, 0), 1)), srcAlpha: alpha)
            }
        }
    }

    /// The gradient position of a pixel centre for an angular gradient: the clockwise angle from the positive x axis,
    /// measured from `startAngle` and divided by the span of the gradient, wrapped into one turn.
    private static func angularPosition(_ px: Double, _ py: Double, centre: CGPoint, startAngle: Double, span: Double) -> Double {
        let turn = 2 * Double.pi
        var angle = atan2(py - centre.y, px - centre.x) - startAngle
        angle = angle.truncatingRemainder(dividingBy: turn)
        if angle < 0 { angle += turn }
        return span > 0 ? angle / span : 0
    }

    /// The gradient position of a pixel centre for an elliptical gradient: its distance from the centre as a fraction of
    /// the size, measured from `startFraction` and divided by the span of the gradient.
    private static func ellipticalPosition(
        _ px: Double, _ py: Double, centre: CGPoint, size: CGSize, startFraction: Double, span: Double
    ) -> Double {
        let dx = (px - centre.x) / max(size.width, 1)
        let dy = (py - centre.y) / max(size.height, 1)
        let distance = (dx * dx + dy * dy).squareRoot()
        return span > 0 ? (distance - startFraction) / span : (distance >= startFraction + span ? 1 : 0)
    }

    /// The distance from a point to a segment.
    private static func distanceToSegment(_ px: Double, _ py: Double, _ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length2 = dx * dx + dy * dy
        var t = length2 > 0 ? ((px - a.x) * dx + (py - a.y) * dy) / length2 : 0
        t = min(max(t, 0), 1)
        let cx = a.x + t * dx - px
        let cy = a.y + t * dy - py
        return (cx * cx + cy * cy).squareRoot()
    }

    /// Paints each pixel of `rect` with the gradient colour at the position `parameterAt` gives for its centre. The
    /// position is clamped to 0...1, so the first stop covers the start and the last stop covers the rest.
    private func fillGradient(
        _ rect: CGRect,
        stops: [CGGradientStop],
        alpha: Double,
        parameterAt: (Double, Double) -> Double
    ) {
        let minX = max(0, Int(rect.minX))
        let maxX = min(width, Int(ceil(rect.maxX)))
        let minY = max(0, Int(rect.minY))
        let maxY = min(height, Int(ceil(rect.maxY)))
        guard minX < maxX && minY < maxY, !stops.isEmpty else { return }
        for y in minY..<maxY {
            for x in minX..<maxX {
                let t = parameterAt(Double(x) + 0.5, Double(y) + 0.5)
                blendPixel(x: x, y: y, srcColor: Self.gradientColor(stops, at: min(max(t, 0), 1)), srcAlpha: alpha)
            }
        }
    }

    /// Paints each pixel of `rect` with the gradient colour at its distance from `center`: the first stop at
    /// `startRadius`, the last at `endRadius`, and the last stop beyond. Pixels are sampled at their centres.
    private func fillRadialGradient(
        _ rect: CGRect,
        center: CGPoint,
        startRadius: Double,
        endRadius: Double,
        stops: [CGGradientStop],
        alpha: Double
    ) {
        let minX = max(0, Int(rect.minX))
        let maxX = min(width, Int(ceil(rect.maxX)))
        let minY = max(0, Int(rect.minY))
        let maxY = min(height, Int(ceil(rect.maxY)))
        guard minX < maxX && minY < maxY, !stops.isEmpty else { return }
        let span = endRadius - startRadius
        for y in minY..<maxY {
            for x in minX..<maxX {
                let dx = Double(x) + 0.5 - center.x
                let dy = Double(y) + 0.5 - center.y
                let distance = (dx * dx + dy * dy).squareRoot()
                let t = span > 0 ? (distance - startRadius) / span : (distance >= endRadius ? 1 : 0)
                blendPixel(x: x, y: y, srcColor: Self.gradientColor(stops, at: min(max(t, 0), 1)), srcAlpha: alpha)
            }
        }
    }

    /// Paints each pixel of `rect` with the gradient color at its projection onto the `start`-`end` axis.
    private func fillLinearGradient(_ rect: CGRect, start: CGPoint, end: CGPoint, stops: [CGGradientStop], alpha: Double) {
        let minX = max(0, Int(rect.minX))
        let maxX = min(width, Int(ceil(rect.maxX)))
        let minY = max(0, Int(rect.minY))
        let maxY = min(height, Int(ceil(rect.maxY)))
        guard minX < maxX && minY < maxY, !stops.isEmpty else { return }

        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        for y in minY..<maxY {
            for x in minX..<maxX {
                let px = Double(x) + 0.5
                let py = Double(y) + 0.5
                let t = lengthSquared == 0 ? 0 : ((px - start.x) * dx + (py - start.y) * dy) / lengthSquared
                blendPixel(x: x, y: y, srcColor: Self.gradientColor(stops, at: min(max(t, 0), 1)), srcAlpha: alpha)
            }
        }
    }

    /// The color of a sorted-by-location gradient at `t` (0 to 1), interpolated between the two surrounding stops.
    private static func gradientColor(_ stops: [CGGradientStop], at t: Double) -> CGColor {
        let sorted = stops.sorted { $0.location < $1.location }
        guard let first = sorted.first, let last = sorted.last else { return CGColor(red: 0, green: 0, blue: 0, alpha: 0) }
        if t <= first.location { return first.color }
        if t >= last.location { return last.color }
        for (a, b) in zip(sorted, sorted.dropFirst()) where t >= a.location && t <= b.location {
            let span = b.location - a.location
            let f = span == 0 ? 0 : (t - a.location) / span
            return CGColor(
                red: a.color.red + (b.color.red - a.color.red) * f,
                green: a.color.green + (b.color.green - a.color.green) * f,
                blue: a.color.blue + (b.color.blue - a.color.blue) * f,
                alpha: a.color.alpha + (b.color.alpha - a.color.alpha) * f
            )
        }
        return last.color
    }

    private func fillRect(_ rect: CGRect, color: CGColor, alpha: Double) {
        let bounds = clip.bounds.map { Self.intersection(rect, $0) } ?? rect
        let minX = max(0, Int(bounds.minX))
        let maxX = min(width, Int(ceil(bounds.maxX)))
        let minY = max(0, Int(bounds.minY))
        let maxY = min(height, Int(ceil(bounds.maxY)))

        guard minX < maxX && minY < maxY else { return }

        // Opaque fast path: write rows directly without per-pixel blending or bounds checks.
        if color.alpha * alpha >= 0.999 && clip.polygonClips.isEmpty {
            let packed = packPixel(color, alpha: 1.0)
            let w = width
            pixels.withUnsafeMutableBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                for y in minY..<maxY {
                    (base + y * w + minX).update(repeating: packed, count: maxX - minX)
                }
            }
            return
        }

        for y in minY..<maxY {
            for x in minX..<maxX {
                blendPixel(x: x, y: y, srcColor: color, srcAlpha: alpha)
            }
        }
    }

    private func strokeRect(_ rect: CGRect, color: CGColor, lineWidth: Double, alpha: Double) {
        let half = lineWidth / 2.0
        fillRect(CGRect(x: rect.minX - half, y: rect.minY - half, width: rect.width + lineWidth, height: lineWidth), color: color, alpha: alpha)
        fillRect(CGRect(x: rect.minX - half, y: rect.maxY - half, width: rect.width + lineWidth, height: lineWidth), color: color, alpha: alpha)
        fillRect(CGRect(x: rect.minX - half, y: rect.minY + half, width: lineWidth, height: max(0, rect.height - lineWidth)), color: color, alpha: alpha)
        fillRect(CGRect(x: rect.maxX - half, y: rect.minY + half, width: lineWidth, height: max(0, rect.height - lineWidth)), color: color, alpha: alpha)
    }

    private func fillRoundedRect(_ rect: CGRect, rx: Double, ry: Double, color: CGColor, alpha: Double) {
        guard rect.width > 0 && rect.height > 0 else { return }
        let radius = max(1.0, min(rx, min(rect.width / 2.0, rect.height / 2.0)))
        let minX = max(0, Int(rect.minX))
        let maxX = min(width, Int(ceil(rect.maxX)))
        let minY = max(0, Int(rect.minY))
        let maxY = min(height, Int(ceil(rect.maxY)))

        guard minX < maxX && minY < maxY else { return }

        let innerLeft = rect.minX + radius
        let innerRight = rect.maxX - radius
        let innerTop = rect.minY + radius
        let innerBottom = rect.maxY - radius

        for y in minY..<maxY {
            let dy = Double(y) + 0.5
            for x in minX..<maxX {
                let dx = Double(x) + 0.5
                var inside = true
                if dx < innerLeft && dy < innerTop {
                    inside = hypot(dx - innerLeft, dy - innerTop) <= radius
                } else if dx > innerRight && dy < innerTop {
                    inside = hypot(dx - innerRight, dy - innerTop) <= radius
                } else if dx < innerLeft && dy > innerBottom {
                    inside = hypot(dx - innerLeft, dy - innerBottom) <= radius
                } else if dx > innerRight && dy > innerBottom {
                    inside = hypot(dx - innerRight, dy - innerBottom) <= radius
                }
                if inside {
                    blendPixel(x: x, y: y, srcColor: color, srcAlpha: alpha)
                }
            }
        }
    }

    private func fillEllipse(_ rect: CGRect, color: CGColor, alpha: Double) {
        let rx = rect.width / 2.0
        let ry = rect.height / 2.0
        guard rx > 0 && ry > 0 else { return }
        let cx = rect.minX + rx
        let cy = rect.minY + ry

        let minX = max(0, Int(rect.minX))
        let maxX = min(width, Int(ceil(rect.maxX)))
        let minY = max(0, Int(rect.minY))
        let maxY = min(height, Int(ceil(rect.maxY)))

        guard minX < maxX && minY < maxY else { return }

        for y in minY..<maxY {
            let dy = (Double(y) + 0.5 - cy) / ry
            for x in minX..<maxX {
                let dx = (Double(x) + 0.5 - cx) / rx
                if (dx * dx + dy * dy) <= 1.0 {
                    blendPixel(x: x, y: y, srcColor: color, srcAlpha: alpha)
                }
            }
        }
    }

    private func strokeEllipse(_ rect: CGRect, color: CGColor, lineWidth: Double, alpha: Double) {
        let rx = rect.width / 2.0
        let ry = rect.height / 2.0
        guard rx > 0 && ry > 0 else { return }
        let cx = rect.minX + rx
        let cy = rect.minY + ry

        let minX = max(0, Int(rect.minX - lineWidth))
        let maxX = min(width, Int(ceil(rect.maxX + lineWidth)))
        let minY = max(0, Int(rect.minY - lineWidth))
        let maxY = min(height, Int(ceil(rect.maxY + lineWidth)))

        guard minX < maxX && minY < maxY else { return }

        let halfW = lineWidth / (2.0 * min(rx, ry))

        for y in minY..<maxY {
            let dy = (Double(y) + 0.5 - cy) / ry
            for x in minX..<maxX {
                let dx = (Double(x) + 0.5 - cx) / rx
                let dist = sqrt(dx * dx + dy * dy)
                if abs(dist - 1.0) <= halfW {
                    blendPixel(x: x, y: y, srcColor: color, srcAlpha: alpha)
                }
            }
        }
    }

    private func fillPath(_ path: CGPath, color: CGColor, alpha: Double, evenOdd: Bool = false) {
        guard scale.isFinite, scale > 0 else { return }
        let subpaths = path.flattenedSubpaths().map { points in
            points.map { device($0) }
        }
        let allPoints = subpaths.flatMap { $0 }
        guard !allPoints.isEmpty,
              allPoints.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
            return
        }

        let minY = Int(floor(max(0, min(Double(height), allPoints.map(\.y).min() ?? 0))))
        let maxY = Int(ceil(max(0, min(Double(height), allPoints.map(\.y).max() ?? 0))))
        guard minY < maxY else { return }

        let minXBound = Int(floor(max(0, min(Double(width), allPoints.map(\.x).min() ?? 0))))
        let maxXBound = Int(ceil(max(0, min(Double(width), allPoints.map(\.x).max() ?? 0))))
        guard minXBound < maxXBound else { return }

        if !antialiasState.antialiasing {
            // Aliased fill: single binary sample at each pixel center (x + 0.5, y + 0.5), matching CoreGraphics.
            var crossings: [(x: Double, delta: Int)] = []
            for y in minY..<maxY {
                let scanY = Double(y) + 0.5
                crossings.removeAll(keepingCapacity: true)
                for points in subpaths where points.count > 1 {
                    for index in points.indices {
                        let start = points[index]
                        let end = points[(index + 1) % points.count]
                        let upward = start.y <= scanY && end.y > scanY
                        let downward = end.y <= scanY && start.y > scanY
                        guard upward || downward else { continue }
                        let fraction = (scanY - start.y) / (end.y - start.y)
                        crossings.append((start.x + fraction * (end.x - start.x), upward ? 1 : -1))
                    }
                }
                guard crossings.count > 1 else { continue }
                crossings.sort { $0.x < $1.x }
                func fillBinarySpan(left: Double, right: Double) {
                    let firstX = max(minXBound, Int(ceil(left - 0.5)))
                    let lastX = min(maxXBound - 1, Int(floor(right - 0.5)))
                    guard firstX <= lastX else { return }
                    for x in firstX...lastX {
                        blendPixel(x: x, y: y, srcColor: color, srcAlpha: alpha)
                    }
                }
                if evenOdd {
                    for index in stride(from: 0, to: crossings.count - 1, by: 2) {
                        fillBinarySpan(left: crossings[index].x, right: crossings[index + 1].x)
                    }
                } else {
                    var winding = 0
                    var spanStart: Double?
                    for crossing in crossings {
                        let wasInside = winding != 0
                        winding += crossing.delta
                        let isInside = winding != 0
                        if !wasInside && isInside {
                            spanStart = crossing.x
                        } else if wasInside && !isInside, let left = spanStart {
                            fillBinarySpan(left: left, right: crossing.x)
                            spanStart = nil
                        }
                    }
                }
            }
            return
        }

        let subSamples = 8
        let invSamples = 1.0 / Double(subSamples)
        let spanWidth = maxXBound - minXBound
        var coverage = [Double](repeating: 0, count: spanWidth)
        var crossings: [(x: Double, delta: Int)] = []

        func accumulateSpan(left: Double, right: Double) {
            let clampedLeft = max(Double(minXBound), min(Double(maxXBound), left))
            let clampedRight = max(Double(minXBound), min(Double(maxXBound), right))
            guard clampedLeft < clampedRight else { return }
            let firstX = Int(floor(clampedLeft))
            let lastX = min(maxXBound - 1, Int(floor(clampedRight - 1e-12)))
            guard firstX <= lastX else { return }
            if firstX == lastX {
                coverage[firstX - minXBound] += (clampedRight - clampedLeft) * invSamples
            } else {
                coverage[firstX - minXBound] += (Double(firstX + 1) - clampedLeft) * invSamples
                if firstX + 1 < lastX {
                    for x in (firstX + 1)..<lastX {
                        coverage[x - minXBound] += invSamples
                    }
                }
                coverage[lastX - minXBound] += (clampedRight - Double(lastX)) * invSamples
            }
        }

        for y in minY..<maxY {
            for i in 0..<spanWidth { coverage[i] = 0 }

            for sample in 0..<subSamples {
                let scanY = Double(y) + (Double(sample) + 0.5) * invSamples
                crossings.removeAll(keepingCapacity: true)
                for points in subpaths where points.count > 1 {
                    for index in points.indices {
                        let start = points[index]
                        let end = points[(index + 1) % points.count]
                        let upward = start.y <= scanY && end.y > scanY
                        let downward = end.y <= scanY && start.y > scanY
                        guard upward || downward else {
                            continue
                        }
                        let fraction = (scanY - start.y) / (end.y - start.y)
                        crossings.append((start.x + fraction * (end.x - start.x), upward ? 1 : -1))
                    }
                }

                guard crossings.count > 1 else { continue }
                crossings.sort { $0.x < $1.x }
                if evenOdd {
                    for index in stride(from: 0, to: crossings.count - 1, by: 2) {
                        accumulateSpan(left: crossings[index].x, right: crossings[index + 1].x)
                    }
                } else {
                    var winding = 0
                    var spanStart: Double?
                    for crossing in crossings {
                        let wasInside = winding != 0
                        winding += crossing.delta
                        let isInside = winding != 0
                        if !wasInside && isInside {
                            spanStart = crossing.x
                        } else if wasInside && !isInside, let left = spanStart {
                            accumulateSpan(left: left, right: crossing.x)
                            spanStart = nil
                        }
                    }
                }
            }

            for offset in 0..<spanWidth {
                let cov = coverage[offset]
                if cov > 0.001 {
                    blendPixel(x: minXBound + offset, y: y, srcColor: color, srcAlpha: alpha * min(1.0, cov))
                }
            }
        }
    }

    private func strokePath(_ path: CGPath, color: CGColor, lineWidth: Double, alpha: Double) {
        guard scale.isFinite, scale > 0, lineWidth.isFinite, lineWidth > 0 else { return }
        let subpaths = path.flattenedSubpaths().map { points in
            points.map { device($0) }
        }
        guard subpaths.flatMap({ $0 }).allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return }
        for points in subpaths where points.count > 1 {
            for index in 1..<points.count {
                strokeSegment(
                    from: points[index - 1],
                    to: points[index],
                    color: color,
                    lineWidth: lineWidth,
                    alpha: alpha
                )
            }
        }
    }

    private func strokeSegment(
        from start: CGPoint,
        to end: CGPoint,
        color: CGColor,
        lineWidth: Double,
        alpha: Double
    ) {
        let radius = lineWidth / 2
        let minX = Int(floor(max(0, min(Double(width), min(start.x, end.x) - radius))))
        let maxX = Int(ceil(max(0, min(Double(width), max(start.x, end.x) + radius))))
        let minY = Int(floor(max(0, min(Double(height), min(start.y, end.y) - radius))))
        let maxY = Int(ceil(max(0, min(Double(height), max(start.y, end.y) + radius))))
        guard minX < maxX, minY < maxY else { return }

        let deltaX = end.x - start.x
        let deltaY = end.y - start.y
        let lengthSquared = deltaX * deltaX + deltaY * deltaY
        for y in minY..<maxY {
            for x in minX..<maxX {
                let pointX = Double(x) + 0.5
                let pointY = Double(y) + 0.5
                let projection = lengthSquared == 0
                    ? 0
                    : max(0, min(1, ((pointX - start.x) * deltaX + (pointY - start.y) * deltaY) / lengthSquared))
                let nearestX = start.x + projection * deltaX
                let nearestY = start.y + projection * deltaY
                let distanceX = pointX - nearestX
                let distanceY = pointY - nearestY
                if distanceX * distanceX + distanceY * distanceY <= radius * radius {
                    blendPixel(x: x, y: y, srcColor: color, srcAlpha: alpha)
                }
            }
        }
    }

    private func drawSimpleText(
        _ text: String,
        frame: CGRect,
        fontName: String,
        fontSize: Double,
        color: CGColor
    ) {
        #if canImport(AppKit)
        drawNativeText(text, frame: frame, fontName: fontName, fontSize: fontSize, color: color)
        #else
        let g = max(1, Int(scale.rounded()))
        var cursorX = Int(frame.minX)
        let cursorY = Int(frame.minY)
        for char in text {
            if cursorX + 8 * g >= width { break }
            let glyph = CharacterGlyphs.bitmap(for: char)
            for row in 0..<8 {
                let mask = glyph[row]
                for col in 0..<8 {
                    if (mask & (1 << (7 - col))) != 0 {
                        for dy in 0..<g {
                            for dx in 0..<g {
                                blendPixel(x: cursorX + col * g + dx, y: cursorY + row * g + dy, srcColor: color, srcAlpha: 1.0)
                            }
                        }
                    }
                }
            }
            cursorX += 8 * g
        }
        #endif
    }

    #if canImport(AppKit)
    private func drawNativeText(
        _ text: String,
        frame: CGRect,
        fontName: String,
        fontSize: Double,
        color: CGColor
    ) {
        guard !text.isEmpty, frame.width > 0, frame.height > 0 else { return }

        let bitmapWidth = max(1, min(width, Int(ceil(frame.width))))
        let bitmapHeight = max(1, min(height, Int(ceil(frame.height))))
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: bitmapWidth,
            pixelsHigh: bitmapHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            assertionFailure("Could not allocate a bitmap for text rendering")
            return
        }
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            assertionFailure("Could not create a graphics context for text rendering")
            return
        }

        let scaledFontSize = CGFloat(max(1, fontSize * scale))
        let font: NSFont
        if fontName == "System" || fontName == "Segoe UI Variable" {
            font = NSFont.systemFont(ofSize: scaledFontSize)
        } else {
            font = NSFont(name: fontName, size: scaledFontSize) ?? NSFont.systemFont(ofSize: scaledFontSize)
        }

        let foregroundColor: NSColor
        if color.red == 0, color.green == 0, color.blue == 0 {
            foregroundColor = NSColor.labelColor.withAlphaComponent(CGFloat(color.alpha))
        } else {
            foregroundColor = NSColor(
                srgbRed: CGFloat(color.red),
                green: CGFloat(color.green),
                blue: CGFloat(color.blue),
                alpha: CGFloat(color.alpha)
            )
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let cg = context.cgContext
        cg.setAllowsAntialiasing(antialiasState.antialiasing)
        cg.setShouldAntialias(antialiasState.antialiasing)
        cg.setAllowsFontSmoothing(antialiasState.fontSmoothing)
        cg.setShouldSmoothFonts(antialiasState.fontSmoothing)
        cg.setAllowsFontSubpixelPositioning(antialiasState.fontSubpixelPositioning)
        cg.setShouldSubpixelPositionFonts(antialiasState.fontSubpixelPositioning)
        cg.setAllowsFontSubpixelQuantization(antialiasState.fontSubpixelQuantization)
        cg.setShouldSubpixelQuantizeFonts(antialiasState.fontSubpixelQuantization)
        (text as NSString).draw(
            at: CoreGraphics.CGPoint(x: 0, y: 0),
            withAttributes: [.font: font, .foregroundColor: foregroundColor]
        )
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        let originX = Int(frame.minX.rounded(.down))
        let originY = Int(frame.minY.rounded(.down))
        for sourceY in 0..<bitmapHeight {
            let destinationY = originY + bitmapHeight - sourceY - 1
            for sourceX in 0..<bitmapWidth {
                guard let source = bitmap.colorAt(x: sourceX, y: sourceY),
                      let rgb = source.usingColorSpace(.deviceRGB) else {
                    continue
                }
                let alpha = Double(rgb.alphaComponent)
                guard alpha > 0.001 else { continue }
                let sourceColor = CGColor(
                    red: Double(rgb.redComponent),
                    green: Double(rgb.greenComponent),
                    blue: Double(rgb.blueComponent),
                    alpha: 1
                )
                blendPixel(
                    x: originX + sourceX,
                    y: destinationY,
                    srcColor: sourceColor,
                    srcAlpha: alpha
                )
            }
        }
    }
    #endif

    public func exportBMPData() -> [UInt8] {
        let headerSize = 54
        let imageSize = width * height * 4
        let fileSize = headerSize + imageSize

        var data = [UInt8](repeating: 0, count: fileSize)

        data[0] = 0x42 // 'B'
        data[1] = 0x4D // 'M'
        data[2] = UInt8(fileSize & 0xFF)
        data[3] = UInt8((fileSize >> 8) & 0xFF)
        data[4] = UInt8((fileSize >> 16) & 0xFF)
        data[5] = UInt8((fileSize >> 24) & 0xFF)

        data[10] = UInt8(headerSize)

        data[14] = 40
        data[18] = UInt8(width & 0xFF)
        data[19] = UInt8((width >> 8) & 0xFF)
        data[20] = UInt8((width >> 16) & 0xFF)
        data[21] = UInt8((width >> 24) & 0xFF)

        let rawHeight = UInt32(bitPattern: Int32(-height))
        data[22] = UInt8(rawHeight & 0xFF)
        data[23] = UInt8((rawHeight >> 8) & 0xFF)
        data[24] = UInt8((rawHeight >> 16) & 0xFF)
        data[25] = UInt8((rawHeight >> 24) & 0xFF)

        data[26] = 1
        data[28] = 32

        var offset = headerSize
        for pixel in pixels {
            data[offset]     = UInt8(pixel & 0xFF)
            data[offset + 1] = UInt8((pixel >> 8) & 0xFF)
            data[offset + 2] = UInt8((pixel >> 16) & 0xFF)
            data[offset + 3] = UInt8((pixel >> 24) & 0xFF)
            offset += 4
        }

        return data
    }
}

private enum CharacterGlyphs {
    static func bitmap(for char: Character) -> [UInt8] {
        switch char {
        case "A", "a": return [0x18, 0x24, 0x42, 0x7E, 0x42, 0x42, 0x42, 0x00]
        case "B", "b": return [0x7C, 0x42, 0x42, 0x7C, 0x42, 0x42, 0x7C, 0x00]
        case "C", "c": return [0x3C, 0x42, 0x40, 0x40, 0x40, 0x42, 0x3C, 0x00]
        case "D", "d": return [0x78, 0x44, 0x42, 0x42, 0x42, 0x44, 0x78, 0x00]
        case "E", "e": return [0x7E, 0x40, 0x40, 0x7C, 0x40, 0x40, 0x7E, 0x00]
        case "F", "f": return [0x7E, 0x40, 0x40, 0x7C, 0x40, 0x40, 0x40, 0x00]
        case "G", "g": return [0x3C, 0x42, 0x40, 0x4E, 0x42, 0x42, 0x3C, 0x00]
        case "H", "h": return [0x42, 0x42, 0x42, 0x7E, 0x42, 0x42, 0x42, 0x00]
        case "I", "i": return [0x3C, 0x18, 0x18, 0x18, 0x18, 0x18, 0x3C, 0x00]
        case "O", "o": return [0x3C, 0x42, 0x42, 0x42, 0x42, 0x42, 0x3C, 0x00]
        case "S", "s": return [0x3C, 0x42, 0x40, 0x3C, 0x02, 0x42, 0x3C, 0x00]
        case "T", "t": return [0x7E, 0x18, 0x18, 0x18, 0x18, 0x18, 0x18, 0x00]
        case "0"..."9": return [0x3C, 0x46, 0x4A, 0x52, 0x62, 0x42, 0x3C, 0x00]
        case " ": return [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        default: return [0x7E, 0x42, 0x5A, 0x5A, 0x42, 0x7E, 0x00, 0x00]
        }
    }
}
