import Foundation

public final class CGContext: @unchecked Sendable {
    public var bounds: CGRect
    public var fillColor: CGColor = .black
    public var strokeColor: CGColor = .black
    public var lineWidth: Double = 1.0
    public var alpha: Double = 1.0
    public var transform: CGAffineTransform = .identity

    private var gstateStack: [(fill: CGColor, stroke: CGColor, width: Double, alpha: Double, transform: CGAffineTransform)] = []

    public weak var renderTarget: (any D2DRenderTargetBackend)?

    public init(bounds: CGRect, renderTarget: (any D2DRenderTargetBackend)? = nil) {
        self.bounds = bounds
        self.renderTarget = renderTarget
    }

    public func saveGState() {
        gstateStack.append((fillColor, strokeColor, lineWidth, alpha, transform))
    }

    public func restoreGState() {
        guard let state = gstateStack.popLast() else { return }
        self.fillColor = state.fill
        self.strokeColor = state.stroke
        self.lineWidth = state.width
        self.alpha = state.alpha
        self.transform = state.transform
    }

    public func setFillColor(_ color: CGColor) { self.fillColor = color }
    public func setStrokeColor(_ color: CGColor) { self.strokeColor = color }
    public func setLineWidth(_ width: Double) { self.lineWidth = width }
    public func setAlpha(_ alpha: Double) { self.alpha = alpha }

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

    public private(set) var drawingCommands: [DrawingCommand] = []

    public func clearCommands() {
        drawingCommands.removeAll(keepingCapacity: true)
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

    public func flush() {
        if let rt = renderTarget {
            rt.execute(commands: drawingCommands)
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
