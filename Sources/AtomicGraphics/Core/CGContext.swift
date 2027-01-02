import Foundation
#if canImport(CoreGraphics)
import enum CoreGraphics.CGInterpolationQuality
import class CoreGraphics.CGImage
#endif

public final class CGContext: @unchecked Sendable {
    public var bounds: CGRect
    public var fillColor: CGColor = .black
    public var strokeColor: CGColor = .black
    public var lineWidth: Double = 1.0
    public var alpha: Double = 1.0
    public var transform: CGAffineTransform = .identity
    public var font: CGFont? = nil
    public var fontSize: Double = 12.0

    /// The text matrix mapping text space to user space (`CoreGraphics.CGContext.textMatrix`).
    /// As in CoreGraphics, `textMatrix` is NOT part of the saved graphics state (`saveGState`/`restoreGState`).
    public var textMatrix: CGAffineTransform = .identity

    /// The current text position (`CoreGraphics.CGContext.textPosition`), stored in `textMatrix.tx`/`ty`.
    public var textPosition: CGPoint {
        get { CGPoint(x: textMatrix.tx, y: textMatrix.ty) }
        set {
            textMatrix.tx = newValue.x
            textMatrix.ty = newValue.y
        }
    }

    /// Effective antialiasing and font smoothing flags (`allows* && should*`) sent to render backends.
    public struct AntialiasState: Sendable, Equatable {
        public var antialiasing: Bool
        public var fontSmoothing: Bool
        public var fontSubpixelPositioning: Bool
        public var fontSubpixelQuantization: Bool

        public static let `default` = AntialiasState(
            antialiasing: true,
            fontSmoothing: true,
            fontSubpixelPositioning: true,
            fontSubpixelQuantization: true
        )

        public init(
            antialiasing: Bool = true,
            fontSmoothing: Bool = true,
            fontSubpixelPositioning: Bool = true,
            fontSubpixelQuantization: Bool = true
        ) {
            self.antialiasing = antialiasing
            self.fontSmoothing = fontSmoothing
            self.fontSubpixelPositioning = fontSubpixelPositioning
            self.fontSubpixelQuantization = fontSubpixelQuantization
        }
    }

    // CoreGraphics `allows*` settings are context-level (NOT saved/restored by saveGState/restoreGState).
    private var allowsAntialiasingFlag: Bool = true
    private var allowsFontSmoothingFlag: Bool = true
    private var allowsFontSubpixelPositioningFlag: Bool = true
    private var allowsFontSubpixelQuantizationFlag: Bool = true

    // CoreGraphics `should*` settings ARE part of the graphics state (saved/restored by saveGState/restoreGState).
    private var shouldAntialiasFlag: Bool = true
    private var shouldSmoothFontsFlag: Bool = true
    private var shouldSubpixelPositionFontsFlag: Bool = true
    private var shouldSubpixelQuantizeFontsFlag: Bool = true

    /// The effective antialiasing and font smoothing flags currently in effect (`allows && should`).
    public var effectiveAntialiasState: AntialiasState {
        AntialiasState(
            antialiasing: allowsAntialiasingFlag && shouldAntialiasFlag,
            fontSmoothing: allowsFontSmoothingFlag && shouldSmoothFontsFlag,
            fontSubpixelPositioning: allowsFontSubpixelPositioningFlag && shouldSubpixelPositionFontsFlag,
            fontSubpixelQuantization: allowsFontSubpixelQuantizationFlag && shouldSubpixelQuantizeFontsFlag
        )
    }

    private var lastRecordedAntialiasState: AntialiasState = .default

    /// Interpolation quality used by `draw(_:in:)` (`CoreGraphics.CGContext.interpolationQuality`).
    /// Saved and restored by `saveGState()` / `restoreGState()`.
    public var interpolationQuality: CGInterpolationQuality = .default

    private struct GState {
        var fill: CGColor
        var stroke: CGColor
        var width: Double
        var alpha: Double
        var transform: CGAffineTransform
        var font: CGFont?
        var fontSize: Double
        var shouldAntialias: Bool
        var shouldSmoothFonts: Bool
        var shouldSubpixelPositionFonts: Bool
        var shouldSubpixelQuantizeFonts: Bool
        var interpolationQuality: CGInterpolationQuality
    }

    private var gstateStack: [GState] = []

    public weak var renderTarget: (any D2DRenderTargetBackend)?

    public init(bounds: CGRect, renderTarget: (any D2DRenderTargetBackend)? = nil) {
        self.bounds = bounds
        self.renderTarget = renderTarget
    }

    private func recordAntialiasStateIfChanged() {
        let state = effectiveAntialiasState
        if state != lastRecordedAntialiasState {
            lastRecordedAntialiasState = state
            indexedSideOps.append((drawingCommands.count, .antialiasState(state)))
        }
    }

    public func saveGState() {
        gstateStack.append(GState(
            fill: fillColor,
            stroke: strokeColor,
            width: lineWidth,
            alpha: alpha,
            transform: transform,
            font: font,
            fontSize: fontSize,
            shouldAntialias: shouldAntialiasFlag,
            shouldSmoothFonts: shouldSmoothFontsFlag,
            shouldSubpixelPositionFonts: shouldSubpixelPositionFontsFlag,
            shouldSubpixelQuantizeFonts: shouldSubpixelQuantizeFontsFlag,
            interpolationQuality: interpolationQuality
        ))
    }

    public func restoreGState() {
        guard let state = gstateStack.popLast() else { return }
        self.fillColor = state.fill
        self.strokeColor = state.stroke
        self.lineWidth = state.width
        self.alpha = state.alpha
        self.transform = state.transform
        self.font = state.font
        self.fontSize = state.fontSize
        self.shouldAntialiasFlag = state.shouldAntialias
        self.shouldSmoothFontsFlag = state.shouldSmoothFonts
        self.shouldSubpixelPositionFontsFlag = state.shouldSubpixelPositionFonts
        self.shouldSubpixelQuantizeFontsFlag = state.shouldSubpixelQuantizeFonts
        self.interpolationQuality = state.interpolationQuality
        recordAntialiasStateIfChanged()
    }

    public func setFillColor(_ color: CGColor) { self.fillColor = color }
    public func setStrokeColor(_ color: CGColor) { self.strokeColor = color }
    public func setLineWidth(_ width: Double) { self.lineWidth = width }
    public func setAlpha(_ alpha: Double) { self.alpha = alpha }
    public func setFont(_ font: CGFont) { self.font = font }
    public func setFontSize(_ size: Double) { self.fontSize = size }

    /// Sets whether antialiasing is allowed for this context (`CoreGraphics.CGContext.setAllowsAntialiasing`).
    /// Not part of the saved graphics state.
    public func setAllowsAntialiasing(_ allowsAntialiasing: Bool) {
        allowsAntialiasingFlag = allowsAntialiasing
        recordAntialiasStateIfChanged()
    }

    /// Sets whether antialiasing should be used (`CoreGraphics.CGContext.setShouldAntialias`).
    /// Saved and restored by `saveGState()` / `restoreGState()`.
    public func setShouldAntialias(_ shouldAntialias: Bool) {
        shouldAntialiasFlag = shouldAntialias
        recordAntialiasStateIfChanged()
    }

    /// Sets whether font smoothing is allowed for this context (`CoreGraphics.CGContext.setAllowsFontSmoothing`).
    /// Not part of the saved graphics state.
    public func setAllowsFontSmoothing(_ allowsFontSmoothing: Bool) {
        allowsFontSmoothingFlag = allowsFontSmoothing
        recordAntialiasStateIfChanged()
    }

    /// Sets whether font smoothing should be used (`CoreGraphics.CGContext.setShouldSmoothFonts`).
    /// Saved and restored by `saveGState()` / `restoreGState()`.
    public func setShouldSmoothFonts(_ shouldSmoothFonts: Bool) {
        shouldSmoothFontsFlag = shouldSmoothFonts
        recordAntialiasStateIfChanged()
    }

    /// Sets whether subpixel glyph positioning is allowed (`CoreGraphics.CGContext.setAllowsFontSubpixelPositioning`).
    /// Not part of the saved graphics state.
    public func setAllowsFontSubpixelPositioning(_ allowsFontSubpixelPositioning: Bool) {
        allowsFontSubpixelPositioningFlag = allowsFontSubpixelPositioning
        recordAntialiasStateIfChanged()
    }

    /// Sets whether subpixel glyph positioning should be used (`CoreGraphics.CGContext.setShouldSubpixelPositionFonts`).
    /// Saved and restored by `saveGState()` / `restoreGState()`.
    public func setShouldSubpixelPositionFonts(_ shouldSubpixelPositionFonts: Bool) {
        shouldSubpixelPositionFontsFlag = shouldSubpixelPositionFonts
        recordAntialiasStateIfChanged()
    }

    /// Sets whether subpixel glyph quantization is allowed (`CoreGraphics.CGContext.setAllowsFontSubpixelQuantization`).
    /// Not part of the saved graphics state.
    public func setAllowsFontSubpixelQuantization(_ allowsFontSubpixelQuantization: Bool) {
        allowsFontSubpixelQuantizationFlag = allowsFontSubpixelQuantization
        recordAntialiasStateIfChanged()
    }

    /// Sets whether subpixel glyph quantization should be used (`CoreGraphics.CGContext.setShouldSubpixelQuantizeFonts`).
    /// Saved and restored by `saveGState()` / `restoreGState()`.
    public func setShouldSubpixelQuantizeFonts(_ shouldSubpixelQuantizeFonts: Bool) {
        shouldSubpixelQuantizeFontsFlag = shouldSubpixelQuantizeFonts
        recordAntialiasStateIfChanged()
    }

    public var ctm: CGAffineTransform { transform }

    public func concatenate(_ ctm: CGAffineTransform) {
        self.transform = ctm.concatenating(self.transform)
    }

    public func translateBy(x tx: Double, y ty: Double) {
        concatenate(CGAffineTransform(translationX: tx, y: ty))
    }

    public func scaleBy(x sx: Double, y sy: Double) {
        concatenate(CGAffineTransform(scaleX: sx, y: sy))
    }

    public func rotate(by angle: Double) {
        concatenate(CGAffineTransform(rotationAngle: angle))
    }

    private func transformedAxisAlignedRect(_ rect: CGRect) -> CGRect {
        if transform.isIdentity { return rect }
        let p1 = CGPoint(x: rect.minX, y: rect.minY).applying(transform)
        let p2 = CGPoint(x: rect.maxX, y: rect.maxY).applying(transform)
        return CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
    }

    private func transformedBoundingRect(_ rect: CGRect) -> CGRect {
        if transform.isIdentity { return rect }
        if transform.isAxisAligned { return transformedAxisAlignedRect(rect) }
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY).applying(transform),
            CGPoint(x: rect.maxX, y: rect.minY).applying(transform),
            CGPoint(x: rect.maxX, y: rect.maxY).applying(transform),
            CGPoint(x: rect.minX, y: rect.maxY).applying(transform),
        ]
        let minX = corners.map(\.x).min() ?? 0
        let maxX = corners.map(\.x).max() ?? 0
        let minY = corners.map(\.y).min() ?? 0
        let maxY = corners.map(\.y).max() ?? 0
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func transformedPolygons(_ polygons: [[CGPoint]]) -> [[CGPoint]] {
        if transform.isIdentity { return polygons }
        return polygons.map { $0.map { $0.applying(transform) } }
    }

    private func transformedLineWidth(_ width: Double) -> Double {
        transform.isIdentity ? width : width * transform.strokeScale
    }

    public func fill(_ rect: CGRect) {
        if transform.isIdentity {
            drawingCommands.append(.fillRect(rect, fillColor, alpha))
        } else if transform.isAxisAligned {
            drawingCommands.append(.fillRect(transformedAxisAlignedRect(rect), fillColor, alpha))
        } else {
            let path = CGPath(rect: rect).transformed(by: transform)
            drawingCommands.append(.fillPath(path, fillColor, alpha))
        }
    }

    /// Limits following drawing to `rect` until `popClip`.
    public func pushClip(in rect: CGRect) {
        if transform.isIdentity {
            drawingCommands.append(.pushClip(rect))
        } else if transform.isAxisAligned {
            drawingCommands.append(.pushClip(transformedAxisAlignedRect(rect)))
        } else {
            let quad = [
                CGPoint(x: rect.minX, y: rect.minY).applying(transform),
                CGPoint(x: rect.maxX, y: rect.minY).applying(transform),
                CGPoint(x: rect.maxX, y: rect.maxY).applying(transform),
                CGPoint(x: rect.minX, y: rect.maxY).applying(transform),
            ]
            drawingCommands.append(.pushClipPolygons([quad]))
        }
    }

    /// Limits following drawing to the inside of `polygons` until `popClip`.
    public func pushClip(polygons: [[CGPoint]]) {
        drawingCommands.append(.pushClipPolygons(transformedPolygons(polygons)))
    }

    /// Ends the clip started by the last `pushClip`.
    public func popClip() {
        drawingCommands.append(.popClip)
    }

    /// Fills `rect` with a linear gradient; `start` and `end` are in the same coordinates as `rect`.
    /// Starts a blur layer of the given radius; the matching `endBlur` blurs and composites it.
    public func beginBlur(radius: Double) {
        drawingCommands.append(.beginBlur(radius: radius))
    }

    /// Ends the blur layer started by the last unmatched `beginBlur`.
    public func endBlur() {
        drawingCommands.append(.endBlur)
    }

    /// Starts a blend layer composited with `mode`; the matching `endBlendLayer` composites it.
    public func beginBlendLayer(_ mode: DrawingBlendMode) {
        drawingCommands.append(.beginBlendLayer(mode))
    }

    /// Ends the blend layer started by the last unmatched `beginBlendLayer`.
    public func endBlendLayer() {
        drawingCommands.append(.endBlendLayer)
    }

    public func fillLinearGradient(in rect: CGRect, start: CGPoint, end: CGPoint, stops: [CGGradientStop]) {
        if transform.isIdentity {
            drawingCommands.append(.fillLinearGradient(rect, start: start, end: end, stops: stops, alpha: alpha))
        } else {
            drawingCommands.append(.fillLinearGradient(
                transformedBoundingRect(rect),
                start: start.applying(transform),
                end: end.applying(transform),
                stops: stops,
                alpha: alpha
            ))
        }
    }

    /// Fills `rect` with an angular gradient around `center`.
    public func fillAngularGradient(in rect: CGRect, center: CGPoint, startAngle: Double, endAngle: Double, stops: [CGGradientStop]) {
        if transform.isIdentity {
            drawingCommands.append(.fillAngularGradient(rect, center: center, startAngle: startAngle, endAngle: endAngle, stops: stops, alpha: alpha))
        } else {
            drawingCommands.append(.fillAngularGradient(
                transformedBoundingRect(rect),
                center: center.applying(transform),
                startAngle: startAngle,
                endAngle: endAngle,
                stops: stops,
                alpha: alpha
            ))
        }
    }

    /// Fills `rect` with an elliptical gradient around `center`.
    public func fillEllipticalGradient(in rect: CGRect, center: CGPoint, startFraction: Double, endFraction: Double, stops: [CGGradientStop]) {
        if transform.isIdentity {
            drawingCommands.append(.fillEllipticalGradient(rect, center: center, startFraction: startFraction, endFraction: endFraction, stops: stops, alpha: alpha))
        } else {
            drawingCommands.append(.fillEllipticalGradient(
                transformedBoundingRect(rect),
                center: center.applying(transform),
                startFraction: startFraction,
                endFraction: endFraction,
                stops: stops,
                alpha: alpha
            ))
        }
    }

    /// Paints a linear gradient in the band of `lineWidth` around `polygons`.
    public func strokeLinearGradient(polygons: [[CGPoint]], lineWidth: Double, start: CGPoint, end: CGPoint, stops: [CGGradientStop]) {
        if transform.isIdentity {
            drawingCommands.append(.strokeLinearGradient(polygons, lineWidth: lineWidth, start: start, end: end, stops: stops, alpha: alpha))
        } else {
            drawingCommands.append(.strokeLinearGradient(
                transformedPolygons(polygons),
                lineWidth: transformedLineWidth(lineWidth),
                start: start.applying(transform),
                end: end.applying(transform),
                stops: stops,
                alpha: alpha
            ))
        }
    }

    /// Paints an angular gradient in the band of `lineWidth` around `polygons`.
    public func strokeAngularGradient(polygons: [[CGPoint]], lineWidth: Double, center: CGPoint, startAngle: Double, endAngle: Double, stops: [CGGradientStop]) {
        if transform.isIdentity {
            drawingCommands.append(.strokeAngularGradient(polygons, lineWidth: lineWidth, center: center, startAngle: startAngle, endAngle: endAngle, stops: stops, alpha: alpha))
        } else {
            drawingCommands.append(.strokeAngularGradient(
                transformedPolygons(polygons),
                lineWidth: transformedLineWidth(lineWidth),
                center: center.applying(transform),
                startAngle: startAngle,
                endAngle: endAngle,
                stops: stops,
                alpha: alpha
            ))
        }
    }

    /// Paints an elliptical gradient in the band of `lineWidth` around `polygons`.
    public func strokeEllipticalGradient(polygons: [[CGPoint]], lineWidth: Double, rect: CGRect, center: CGPoint, startFraction: Double, endFraction: Double, stops: [CGGradientStop]) {
        if transform.isIdentity {
            drawingCommands.append(.strokeEllipticalGradient(polygons, lineWidth: lineWidth, rect: rect, center: center, startFraction: startFraction, endFraction: endFraction, stops: stops, alpha: alpha))
        } else {
            drawingCommands.append(.strokeEllipticalGradient(
                transformedPolygons(polygons),
                lineWidth: transformedLineWidth(lineWidth),
                rect: transformedBoundingRect(rect),
                center: center.applying(transform),
                startFraction: startFraction,
                endFraction: endFraction,
                stops: stops,
                alpha: alpha
            ))
        }
    }

    /// Paints a radial gradient in the band of `lineWidth` around `polygons`.
    public func strokeRadialGradient(polygons: [[CGPoint]], lineWidth: Double, center: CGPoint, startRadius: Double, endRadius: Double, stops: [CGGradientStop]) {
        if transform.isIdentity {
            drawingCommands.append(.strokeRadialGradient(polygons, lineWidth: lineWidth, center: center, startRadius: startRadius, endRadius: endRadius, stops: stops, alpha: alpha))
        } else {
            let scale = transform.strokeScale
            drawingCommands.append(.strokeRadialGradient(
                transformedPolygons(polygons),
                lineWidth: lineWidth * scale,
                center: center.applying(transform),
                startRadius: startRadius * scale,
                endRadius: endRadius * scale,
                stops: stops,
                alpha: alpha
            ))
        }
    }

    /// Fills `rect` with a radial gradient around `center`, from `startRadius` (first stop) to `endRadius` (last stop).
    public func fillRadialGradient(in rect: CGRect, center: CGPoint, startRadius: Double, endRadius: Double, stops: [CGGradientStop]) {
        if transform.isIdentity {
            drawingCommands.append(.fillRadialGradient(rect, center: center, startRadius: startRadius, endRadius: endRadius, stops: stops, alpha: alpha))
        } else {
            let scale = transform.strokeScale
            drawingCommands.append(.fillRadialGradient(
                transformedBoundingRect(rect),
                center: center.applying(transform),
                startRadius: startRadius * scale,
                endRadius: endRadius * scale,
                stops: stops,
                alpha: alpha
            ))
        }
    }

    public func stroke(_ rect: CGRect) {
        if transform.isIdentity {
            drawingCommands.append(.strokeRect(rect, strokeColor, lineWidth, alpha))
        } else if transform.isAxisAligned {
            drawingCommands.append(.strokeRect(transformedAxisAlignedRect(rect), strokeColor, transformedLineWidth(lineWidth), alpha))
        } else {
            let path = CGPath(rect: rect).transformed(by: transform)
            drawingCommands.append(.strokePath(path, strokeColor, transformedLineWidth(lineWidth), alpha))
        }
    }

    public func fillPath(_ path: CGPath) {
        fillPath(path, using: .winding)
    }

    public func fillPath(_ path: CGPath, using rule: CGPathFillRule) {
        let effective = path.transformed(by: transform)
        effective.fillRule = rule
        drawingCommands.append(.fillPath(effective, fillColor, alpha))
    }

    public func strokePath(_ path: CGPath) {
        let effective = transform.isIdentity ? path : path.transformed(by: transform)
        drawingCommands.append(.strokePath(effective, strokeColor, transformedLineWidth(lineWidth), alpha))
    }

    public func fillEllipse(in rect: CGRect) {
        if transform.isIdentity {
            drawingCommands.append(.fillEllipse(rect, fillColor, alpha))
        } else if transform.isAxisAligned {
            drawingCommands.append(.fillEllipse(transformedAxisAlignedRect(rect), fillColor, alpha))
        } else {
            let path = CGPath(ellipseIn: rect).transformed(by: transform)
            drawingCommands.append(.fillPath(path, fillColor, alpha))
        }
    }

    public func strokeEllipse(in rect: CGRect) {
        if transform.isIdentity {
            drawingCommands.append(.strokeEllipse(rect, strokeColor, lineWidth, alpha))
        } else if transform.isAxisAligned {
            drawingCommands.append(.strokeEllipse(transformedAxisAlignedRect(rect), strokeColor, transformedLineWidth(lineWidth), alpha))
        } else {
            let path = CGPath(ellipseIn: rect).transformed(by: transform)
            drawingCommands.append(.strokePath(path, strokeColor, transformedLineWidth(lineWidth), alpha))
        }
    }

    public enum DrawingCommand: Sendable, Equatable {
        case fillRect(CGRect, CGColor, Double)
        case strokeRect(CGRect, CGColor, Double, Double)
        case fillRoundedRect(CGRect, Double, Double, CGColor, Double)
        case fillEllipse(CGRect, CGColor, Double)
        case strokeEllipse(CGRect, CGColor, Double, Double)
        case fillPath(CGPath, CGColor, Double)
        case strokePath(CGPath, CGColor, Double, Double)
        case drawText(String, CGRect, String, Double, CGColor)
        /// Limits drawing to `rect` until the matching `popClip`. Nested clips intersect.
        case pushClip(CGRect)
        /// Limits drawing to the inside of the polygons (even-odd) until `popClip`. Each polygon is one subpath.
        case pushClipPolygons([[CGPoint]])
        /// Restores the clip in effect before the last `pushClip`.
        case popClip
        /// A linear gradient filling `rect`: `start` and `end` are in the same coordinates as `rect`.
        case fillLinearGradient(CGRect, start: CGPoint, end: CGPoint, stops: [CGGradientStop], alpha: Double)
        /// A radial gradient filling `rect`: colour runs from `startRadius` to `endRadius` around `center`, in the same
        /// coordinates as `rect`.
        case fillRadialGradient(CGRect, center: CGPoint, startRadius: Double, endRadius: Double, stops: [CGGradientStop], alpha: Double)
        /// An angular gradient filling `rect`: colour turns clockwise around `center`, from `startAngle` to `endAngle`
        /// (radians, zero on the positive x axis).
        case fillAngularGradient(CGRect, center: CGPoint, startAngle: Double, endAngle: Double, stops: [CGGradientStop], alpha: Double)
        /// An elliptical gradient filling `rect`: the distance from `center`, as a fraction of the rect's size, runs from
        /// `startFraction` to `endFraction`.
        case fillEllipticalGradient(CGRect, center: CGPoint, startFraction: Double, endFraction: Double, stops: [CGGradientStop], alpha: Double)
        /// A linear gradient painted in the band of `lineWidth` around the polygons (each polygon is a closed outline).
        case strokeLinearGradient([[CGPoint]], lineWidth: Double, start: CGPoint, end: CGPoint, stops: [CGGradientStop], alpha: Double)
        /// An angular gradient painted in the band of `lineWidth` around the polygons.
        case strokeAngularGradient([[CGPoint]], lineWidth: Double, center: CGPoint, startAngle: Double, endAngle: Double, stops: [CGGradientStop], alpha: Double)
        /// An elliptical gradient painted in the band of `lineWidth`; the fractions are of `rect`'s size.
        case strokeEllipticalGradient([[CGPoint]], lineWidth: Double, rect: CGRect, center: CGPoint, startFraction: Double, endFraction: Double, stops: [CGGradientStop], alpha: Double)
        /// A radial gradient painted in the band of `lineWidth` around the polygons.
        case strokeRadialGradient([[CGPoint]], lineWidth: Double, center: CGPoint, startRadius: Double, endRadius: Double, stops: [CGGradientStop], alpha: Double)
        /// Starts drawing into a transparent layer that is blurred by `radius` and composited at `endBlur`.
        case beginBlur(radius: Double)
        /// Blurs the layer started by the matching `beginBlur` and composites it over what was drawn before.
        case endBlur
        /// Starts a layer composited with `mode` over what is beneath it when the matching `endBlendLayer` runs.
        case beginBlendLayer(DrawingBlendMode)
        /// Composites the layer started by the last unmatched `beginBlendLayer`.
        case endBlendLayer
    }

    /// A positioned run of glyphs recorded by `showGlyphs(_:at:)`.
    public struct GlyphRunCommand: Sendable, Equatable {
        public var font: CGFont
        public var fontSize: Double
        public var glyphs: [CGGlyph]
        public var positions: [CGPoint]
        /// Combined transform mapping CoreText Y-up glyph space to target space (`textMatrix.concatenating(ctm)`).
        public var transform: CGAffineTransform
        public var color: CGColor
        public var alpha: Double

        public init(
            font: CGFont,
            fontSize: Double,
            glyphs: [CGGlyph],
            positions: [CGPoint],
            transform: CGAffineTransform,
            color: CGColor,
            alpha: Double
        ) {
            self.font = font
            self.fontSize = fontSize
            self.glyphs = glyphs
            self.positions = positions
            self.transform = transform
            self.color = color
            self.alpha = alpha
        }
    }

    /// A bitmap image draw recorded by `draw(_:in:)`.
    public struct ImageDrawCommand: Sendable, Equatable {
        /// Straight (unpremultiplied) 8-bit RGBA pixels, row 0 at top (`pixelWidth * pixelHeight * 4` bytes).
        public var rgba: [UInt8]
        public var pixelWidth: Int
        public var pixelHeight: Int
        /// Destination rectangle in user space prior to `transform`.
        public var rect: CGRect
        /// Current transformation matrix in effect when `draw(_:in:)` was called.
        public var transform: CGAffineTransform
        public var alpha: Double
        public var interpolationQuality: CGInterpolationQuality

        public init(
            rgba: [UInt8],
            pixelWidth: Int,
            pixelHeight: Int,
            rect: CGRect,
            transform: CGAffineTransform,
            alpha: Double,
            interpolationQuality: CGInterpolationQuality
        ) {
            self.rgba = rgba
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.rect = rect
            self.transform = transform
            self.alpha = alpha
            self.interpolationQuality = interpolationQuality
        }
    }

    private enum SideOperation: Sendable {
        case glyphRun(GlyphRunCommand)
        case antialiasState(AntialiasState)
        case drawImage(ImageDrawCommand)
    }

    public private(set) var drawingCommands: [DrawingCommand] = []
    public private(set) var glyphRuns: [GlyphRunCommand] = []
    public private(set) var imageDraws: [ImageDrawCommand] = []
    private var indexedSideOps: [(commandIndex: Int, op: SideOperation)] = []

    /// Draws `image` into `rect`, applying the current `ctm`, `alpha`, and `interpolationQuality`
    /// (`CoreGraphics.CGContext.draw(_:in:)`).
    public func draw(_ image: CGImage, in rect: CGRect) {
        let dest = rect.standardized
        guard dest.width > 0, dest.height > 0 else { return }
        #if canImport(CoreGraphics)
        guard let extracted = _extractStraightRGBA(from: image) else { return }
        let width = extracted.width
        let height = extracted.height
        let rgba = extracted.rgba
        #else
        let width = image.width
        let height = image.height
        let rgba = image._straightRGBA
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return }
        #endif
        let cmd = ImageDrawCommand(
            rgba: rgba,
            pixelWidth: width,
            pixelHeight: height,
            rect: dest,
            transform: transform,
            alpha: alpha,
            interpolationQuality: interpolationQuality
        )
        imageDraws.append(cmd)
        indexedSideOps.append((drawingCommands.count, .drawImage(cmd)))
    }

    /// Records positioned glyphs of the current `font` and `fontSize` (`CoreGraphics.CGContext.showGlyphs(_:at:)`).
    public func showGlyphs(_ glyphs: [CGGlyph], at positions: [CGPoint]) {
        guard let font, fontSize > 0, !glyphs.isEmpty, glyphs.count == positions.count else { return }
        let run = GlyphRunCommand(
            font: font,
            fontSize: fontSize,
            glyphs: glyphs,
            positions: positions,
            transform: textMatrix.concatenating(transform),
            color: fillColor,
            alpha: alpha
        )
        glyphRuns.append(run)
        indexedSideOps.append((drawingCommands.count, .glyphRun(run)))
    }

    public func clearCommands() {
        drawingCommands.removeAll(keepingCapacity: true)
        glyphRuns.removeAll(keepingCapacity: true)
        imageDraws.removeAll(keepingCapacity: true)
        indexedSideOps.removeAll(keepingCapacity: true)
        let current = effectiveAntialiasState
        lastRecordedAntialiasState = .default
        if current != .default {
            lastRecordedAntialiasState = current
            indexedSideOps.append((0, .antialiasState(current)))
        }
    }

    public func fillRoundedRect(in rect: CGRect, cornerRadius: Double) {
        if transform.isIdentity {
            drawingCommands.append(.fillRoundedRect(rect, cornerRadius, cornerRadius, fillColor, alpha))
        } else if transform.isAxisAligned {
            drawingCommands.append(.fillRoundedRect(
                transformedAxisAlignedRect(rect),
                cornerRadius * abs(transform.a),
                cornerRadius * abs(transform.d),
                fillColor,
                alpha
            ))
        } else {
            let path = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius).transformed(by: transform)
            drawingCommands.append(.fillPath(path, fillColor, alpha))
        }
    }

    public func showTextAtPoint(x: Double, y: Double, text: String, fontName: String = "Segoe UI Variable", fontSize: Double = 16.0) {
        let textRect = CGRect(x: x, y: y, width: Double(text.count) * (fontSize * 0.52), height: fontSize * 1.2)
        let effectiveRect = transform.isIdentity ? textRect : transformedBoundingRect(textRect)
        let effectiveSize = transform.isIdentity ? fontSize : fontSize * transform.strokeScale
        drawingCommands.append(.drawText(text, effectiveRect, fontName, effectiveSize, fillColor))
    }

    /// Replays all recorded drawing commands, antialias state changes, and glyph runs onto `target` in exact paint order,
    /// optionally translated by `offset`.
    public func execute(on target: any D2DRenderTargetBackend, translatedBy offset: CGPoint = .zero) {
        let hasOffset = offset.x != 0 || offset.y != 0
        let commands = hasOffset
            ? drawingCommands.map { Self.translated($0, by: offset) }
            : drawingCommands
        if indexedSideOps.isEmpty {
            if !commands.isEmpty {
                target.execute(commands: commands)
            }
            return
        }
        let shift = CGAffineTransform(translationX: offset.x, y: offset.y)
        var cursor = 0
        var touchedAntialias = false
        for entry in indexedSideOps {
            if entry.commandIndex > cursor {
                target.execute(commands: Array(commands[cursor..<entry.commandIndex]))
                cursor = entry.commandIndex
            }
            switch entry.op {
            case .glyphRun(var run):
                if hasOffset {
                    run.transform = run.transform.concatenating(shift)
                }
                target.drawGlyphRun(run)
            case .antialiasState(let state):
                touchedAntialias = true
                target.setAntialiasState(state)
            case .drawImage(var imageCmd):
                if hasOffset {
                    imageCmd.transform = imageCmd.transform.concatenating(shift)
                }
                target.drawImage(imageCmd)
            }
        }
        if cursor < commands.count {
            target.execute(commands: Array(commands[cursor..<commands.count]))
        }
        if touchedAntialias {
            target.setAntialiasState(.default)
        }
    }

    private static func translated(_ command: DrawingCommand, by offset: CGPoint) -> DrawingCommand {
        let shift = CGAffineTransform(translationX: offset.x, y: offset.y)
        func movedPoint(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + offset.x, y: p.y + offset.y) }
        func movedRect(_ r: CGRect) -> CGRect { CGRect(x: r.origin.x + offset.x, y: r.origin.y + offset.y, width: r.size.width, height: r.size.height) }
        func movedPolygon(_ poly: [CGPoint]) -> [CGPoint] { poly.map(movedPoint) }
        switch command {
        case .fillRect(let r, let c, let a): return .fillRect(movedRect(r), c, a)
        case .strokeRect(let r, let c, let w, let a): return .strokeRect(movedRect(r), c, w, a)
        case .fillRoundedRect(let r, let rx, let ry, let c, let a): return .fillRoundedRect(movedRect(r), rx, ry, c, a)
        case .fillEllipse(let r, let c, let a): return .fillEllipse(movedRect(r), c, a)
        case .strokeEllipse(let r, let c, let w, let a): return .strokeEllipse(movedRect(r), c, w, a)
        case .fillPath(let p, let c, let a): return .fillPath(p.transformed(by: shift), c, a)
        case .strokePath(let p, let c, let w, let a): return .strokePath(p.transformed(by: shift), c, w, a)
        case .drawText(let t, let r, let f, let s, let c): return .drawText(t, movedRect(r), f, s, c)
        case .pushClip(let r): return .pushClip(movedRect(r))
        case .pushClipPolygons(let polys): return .pushClipPolygons(polys.map(movedPolygon))
        case .popClip: return .popClip
        case .fillLinearGradient(let r, let s, let e, let stops, let a):
            return .fillLinearGradient(movedRect(r), start: movedPoint(s), end: movedPoint(e), stops: stops, alpha: a)
        case .fillRadialGradient(let r, let c, let sr, let er, let stops, let a):
            return .fillRadialGradient(movedRect(r), center: movedPoint(c), startRadius: sr, endRadius: er, stops: stops, alpha: a)
        case .fillAngularGradient(let r, let c, let sa, let ea, let stops, let a):
            return .fillAngularGradient(movedRect(r), center: movedPoint(c), startAngle: sa, endAngle: ea, stops: stops, alpha: a)
        case .fillEllipticalGradient(let r, let c, let sf, let ef, let stops, let a):
            return .fillEllipticalGradient(movedRect(r), center: movedPoint(c), startFraction: sf, endFraction: ef, stops: stops, alpha: a)
        case .strokeLinearGradient(let polys, let w, let s, let e, let stops, let a):
            return .strokeLinearGradient(polys.map(movedPolygon), lineWidth: w, start: movedPoint(s), end: movedPoint(e), stops: stops, alpha: a)
        case .strokeAngularGradient(let polys, let w, let c, let sa, let ea, let stops, let a):
            return .strokeAngularGradient(polys.map(movedPolygon), lineWidth: w, center: movedPoint(c), startAngle: sa, endAngle: ea, stops: stops, alpha: a)
        case .strokeEllipticalGradient(let polys, let w, let r, let c, let sf, let ef, let stops, let a):
            return .strokeEllipticalGradient(polys.map(movedPolygon), lineWidth: w, rect: movedRect(r), center: movedPoint(c), startFraction: sf, endFraction: ef, stops: stops, alpha: a)
        case .strokeRadialGradient(let polys, let w, let c, let sr, let er, let stops, let a):
            return .strokeRadialGradient(polys.map(movedPolygon), lineWidth: w, center: movedPoint(c), startRadius: sr, endRadius: er, stops: stops, alpha: a)
        case .beginBlur(let radius): return .beginBlur(radius: radius)
        case .endBlur: return .endBlur
        case .beginBlendLayer(let mode): return .beginBlendLayer(mode)
        case .endBlendLayer: return .endBlendLayer
        }
    }

    public func flush() {
        if let rt = renderTarget {
            execute(on: rt)
            rt.executeCommands()
        }
        clearCommands()
    }
}

/// One color stop of a gradient: a color at a position from 0 to 1 along the gradient.
public struct CGGradientStop: Equatable, Sendable {
    public var color: CGColor
    public var location: Double

    public init(color: CGColor, location: Double) {
        self.color = color
        self.location = location
    }
}
