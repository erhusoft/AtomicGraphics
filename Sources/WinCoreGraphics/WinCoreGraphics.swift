#if canImport(Darwin)
import Foundation
@_exported import struct Foundation.CGPoint
@_exported import struct Foundation.CGSize
@_exported import struct Foundation.CGRect
@_exported import struct Foundation.CGAffineTransform
@_exported import struct Foundation.CGVector
@_exported import class CoreGraphics.CGContext
@_exported import class CoreGraphics.CGPath
@_exported import class CoreGraphics.CGColor
@_exported import CoreGraphics
#else
// On Windows / Non-Darwin: Pure Swift definitions backed by Direct2D
#if canImport(WinSDK)
import WinSDK
#endif

// MARK: - Geometry Primitives

public typealias CGFloat = Double

public struct CGPoint: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = CGPoint(x: 0, y: 0)
}

public struct CGSize: Equatable, Hashable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public static let zero = CGSize(width: 0, height: 0)
}

public struct CGVector: Equatable, Hashable, Sendable {
    public var dx: Double
    public var dy: Double

    public init(dx: Double, dy: Double) {
        self.dx = dx
        self.dy = dy
    }

    public static let zero = CGVector(dx: 0, dy: 0)
}

public struct CGRect: Equatable, Hashable, Sendable {
    public var origin: CGPoint
    public var size: CGSize

    public init(origin: CGPoint, size: CGSize) {
        self.origin = origin
        self.size = size
    }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.origin = CGPoint(x: x, y: y)
        self.size = CGSize(width: width, height: height)
    }

    public static let zero = CGRect(origin: .zero, size: .zero)

    public var minX: Double { origin.x }
    public var minY: Double { origin.y }
    public var maxX: Double { origin.x + size.width }
    public var maxY: Double { origin.y + size.height }
    public var midX: Double { origin.x + size.width / 2 }
    public var midY: Double { origin.y + size.height / 2 }
    public var width: Double { size.width }
    public var height: Double { size.height }

    public func insetBy(dx: Double, dy: Double) -> CGRect {
        CGRect(
            x: origin.x + dx,
            y: origin.y + dy,
            width: max(0, size.width - 2 * dx),
            height: max(0, size.height - 2 * dy)
        )
    }

    public func offsetBy(dx: Double, dy: Double) -> CGRect {
        CGRect(x: origin.x + dx, y: origin.y + dy, width: size.width, height: size.height)
    }

    public func contains(_ point: CGPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }
}

public struct CGAffineTransform: Equatable, Hashable, Sendable {
    public var a: Double
    public var b: Double
    public var c: Double
    public var d: Double
    public var tx: Double
    public var ty: Double

    public init(a: Double, b: Double, c: Double, d: Double, tx: Double, ty: Double) {
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.tx = tx
        self.ty = ty
    }

    public static let identity = CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)

    public init(translationX tx: Double, y ty: Double) {
        self.init(a: 1, b: 0, c: 0, d: 1, tx: tx, ty: ty)
    }

    public init(scaleX sx: Double, y sy: Double) {
        self.init(a: sx, b: 0, c: 0, d: sy, tx: 0, ty: 0)
    }

    public init(rotationAngle angle: Double) {
        let cosA = cos(angle)
        let sinA = sin(angle)
        self.init(a: cosA, b: sinA, c: -sinA, d: cosA, tx: 0, ty: 0)
    }

    public func concatenating(_ t2: CGAffineTransform) -> CGAffineTransform {
        CGAffineTransform(
            a: self.a * t2.a + self.b * t2.c,
            b: self.a * t2.b + self.b * t2.d,
            c: self.c * t2.a + self.d * t2.c,
            d: self.c * t2.b + self.d * t2.d,
            tx: self.tx * t2.a + self.ty * t2.c + t2.tx,
            ty: self.tx * t2.b + self.ty * t2.d + t2.ty
        )
    }
}

// MARK: - Color & Styles

public struct CGColor: Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let black = CGColor(red: 0, green: 0, blue: 0)
    public static let white = CGColor(red: 1, green: 1, blue: 1)
    public static let clear = CGColor(red: 0, green: 0, blue: 0, alpha: 0)
}

public enum CGLineCap: Int32, Sendable {
    case butt = 0
    case round = 1
    case square = 2
}

public enum CGLineJoin: Int32, Sendable {
    case miter = 0
    case round = 1
    case bevel = 2
}

public enum CGBlendMode: Int32, Sendable {
    case normal = 0
    case multiply = 1
    case screen = 2
    case overlay = 3
    case darken = 4
    case lighten = 5
    case colorDodge = 6
    case colorBurn = 7
    case softLight = 8
    case hardLight = 9
    case difference = 10
    case exclusion = 11
    case clear = 16
    case copy = 17
    case sourceIn = 18
    case sourceOut = 19
    case sourceAtop = 20
    case destinationOver = 21
    case destinationIn = 22
    case destinationOut = 23
    case destinationAtop = 24
}

// MARK: - CGPath & Vector Geometry

/// Vector path representation, mapped to `ID2D1PathGeometry` on Windows (`CoreGraphics.CGPath`).
public final class CGPath: @unchecked Sendable {
    public enum Element: Equatable, Sendable {
        case moveToPoint(CGPoint)
        case addLineToPoint(CGPoint)
        case addQuadCurveToPoint(control: CGPoint, point: CGPoint)
        case addCurveToPoint(control1: CGPoint, control2: CGPoint, point: CGPoint)
        case closeSubpath
    }

    public private(set) var elements: [Element] = []

    public init() {}

    public init(rect: CGRect) {
        addRect(rect)
    }

    public init(ellipseIn rect: CGRect) {
        addEllipse(in: rect)
    }

    public func move(to point: CGPoint) {
        elements.append(.moveToPoint(point))
    }

    public func addLine(to point: CGPoint) {
        elements.append(.addLineToPoint(point))
    }

    public func addQuadCurve(to point: CGPoint, control: CGPoint) {
        elements.append(.addQuadCurveToPoint(control: control, point: point))
    }

    public func addCurve(to point: CGPoint, control1: CGPoint, control2: CGPoint) {
        elements.append(.addCurveToPoint(control1: control1, control2: control2, point: point))
    }

    public func closeSubpath() {
        elements.append(.closeSubpath)
    }

    public func addRect(_ rect: CGRect) {
        move(to: rect.origin)
        addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        closeSubpath()
    }

    public func addRoundedRect(in rect: CGRect, cornerWidth: Double, cornerHeight: Double) {
        let cw = min(cornerWidth, rect.width / 2)
        let ch = min(cornerHeight, rect.height / 2)
        move(to: CGPoint(x: rect.minX + cw, y: rect.minY))
        addLine(to: CGPoint(x: rect.maxX - cw, y: rect.minY))
        addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + ch), control: CGPoint(x: rect.maxX, y: rect.minY))
        addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - ch))
        addQuadCurve(to: CGPoint(x: rect.maxX - cw, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        addLine(to: CGPoint(x: rect.minX + cw, y: rect.maxY))
        addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - ch), control: CGPoint(x: rect.minX, y: rect.maxY))
        addLine(to: CGPoint(x: rect.minX, y: rect.minY + ch))
        addQuadCurve(to: CGPoint(x: rect.minX + cw, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        closeSubpath()
    }

    public func addEllipse(in rect: CGRect) {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let rx = rect.width / 2
        let ry = rect.height / 2
        let c = 0.5522847498307935
        move(to: CGPoint(x: center.x + rx, y: center.y))
        addCurve(to: CGPoint(x: center.x, y: center.y + ry), control1: CGPoint(x: center.x + rx, y: center.y + c * ry), control2: CGPoint(x: center.x + c * rx, y: center.y + ry))
        addCurve(to: CGPoint(x: center.x - rx, y: center.y), control1: CGPoint(x: center.x - c * rx, y: center.y + ry), control2: CGPoint(x: center.x - rx, y: center.y + c * ry))
        addCurve(to: CGPoint(x: center.x, y: center.y - ry), control1: CGPoint(x: center.x - rx, y: center.y - c * ry), control2: CGPoint(x: center.x - c * rx, y: center.y - ry))
        addCurve(to: CGPoint(x: center.x + rx, y: center.y), control1: CGPoint(x: center.x + c * rx, y: center.y - ry), control2: CGPoint(x: center.x + rx, y: center.y - c * ry))
        closeSubpath()
    }
}

// MARK: - CGContext & Direct2D Drawing Pipeline

/// Abstract drawing context mapped to `ID2D1RenderTarget` on Windows (`CoreGraphics.CGContext`).
public final class CGContext: @unchecked Sendable {
    public private(set) var bounds: CGRect
    public var fillColor: CGColor = .black
    public var strokeColor: CGColor = .black
    public var lineWidth: Double = 1.0
    public var lineCap: CGLineCap = .butt
    public var lineJoin: CGLineJoin = .miter
    public var blendMode: CGBlendMode = .normal
    public var alpha: Double = 1.0
    public var transform: CGAffineTransform = .identity
    
    private var stateStack: [(CGAffineTransform, CGColor, CGColor, Double)] = []

    public init(bounds: CGRect) {
        self.bounds = bounds
    }

    public func saveGState() {
        stateStack.append((transform, fillColor, strokeColor, alpha))
    }

    public func restoreGState() {
        if let top = stateStack.popLast() {
            transform = top.0
            fillColor = top.1
            strokeColor = top.2
            alpha = top.3
        }
    }

    public func setFillColor(_ color: CGColor) {
        self.fillColor = color
    }

    public func setStrokeColor(_ color: CGColor) {
        self.strokeColor = color
    }

    public func setLineWidth(_ width: Double) {
        self.lineWidth = width
    }

    public func setAlpha(_ alpha: Double) {
        self.alpha = alpha
    }

    public func concatenate(_ ctm: CGAffineTransform) {
        self.transform = self.transform.concatenating(ctm)
    }

    public func translateBy(x tx: Double, y ty: Double) {
        concatenate(CGAffineTransform(translationX: tx, y: ty))
    }

    public func scaleBy(x sx: Double, y sy: Double) {
        concatenate(CGAffineTransform(scaleX: sx, y: sy))
    }

    public func fill(_ rect: CGRect) {
        drawingCommands.append(.fillRect(rect, fillColor, alpha))
    }

    public func stroke(_ rect: CGRect) {
        drawingCommands.append(.strokeRect(rect, strokeColor, lineWidth, alpha))
    }

    public func fillPath(_ path: CGPath) {
        drawingCommands.append(.fillPath(path, fillColor, alpha))
    }

    public func strokePath(_ path: CGPath) {
        drawingCommands.append(.strokePath(path, strokeColor, lineWidth, alpha))
    }

    public func fillEllipse(in rect: CGRect) {
        let path = CGPath(ellipseIn: rect)
        fillPath(path)
    }

    public func strokeEllipse(in rect: CGRect) {
        let path = CGPath(ellipseIn: rect)
        strokePath(path)
    }

    // MARK: - Direct2D Drawing Commands Recording
    
    public enum DrawingCommand: Sendable {
        case fillRect(CGRect, CGColor, Double)
        case strokeRect(CGRect, CGColor, Double, Double)
        case fillPath(CGPath, CGColor, Double)
        case strokePath(CGPath, CGColor, Double, Double)
    }

    public private(set) var drawingCommands: [DrawingCommand] = []

    public func clearCommands() {
        drawingCommands.removeAll(keepingCapacity: true)
    }
}
#endif
