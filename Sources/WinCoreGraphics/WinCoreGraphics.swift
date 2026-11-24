#if canImport(Darwin)
import Foundation
@_exported import CoreGraphics
import CDirect2D

extension CGColor {
    public var d2dColor: D2DColor {
        #if canImport(Darwin)
        if let comps = self.components, self.numberOfComponents >= 4 {
            return D2DColor(r: Double(comps[0]), g: Double(comps[1]), b: Double(comps[2]), a: Double(comps[3]))
        }
        return D2DColor(r: 0, g: 0, b: 0, a: Double(self.alpha))
        #else
        return D2DColor(r: self.red, g: self.green, b: self.blue, a: self.alpha)
        #endif
    }
}

/// Protocol defining the hardware rendering operations executed by Direct2D on Windows.
public protocol D2DRenderTargetBackend: AnyObject, Sendable {
    func beginDraw()
    func endDraw() -> Bool
    func clear(color: CGColor)
    func resize(size: CGSize)
    func executeCommands()
    func pushClip(rect: CGRect)
    func popClip()
    func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor)
}

extension D2DRenderTargetBackend {
    public func pushClip(rect: CGRect) {}
    public func popClip() {}
    public func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor) {}
}

/// A software / virtual rasterizer simulating Direct2D GPU rasterization on host systems.
public final class D2DVirtualRenderTarget: D2DRenderTargetBackend, @unchecked Sendable {
    public private(set) var size: CGSize
    public private(set) var isDrawing: Bool = false
    public private(set) var executedCommandCount: Int = 0
    public private(set) var lastClearColor: CGColor?

    public init(size: CGSize) {
        self.size = size
    }

    public func beginDraw() {
        isDrawing = true
        executedCommandCount = 0
    }

    public func endDraw() -> Bool {
        isDrawing = false
        return true
    }

    public func clear(color: CGColor) {
        lastClearColor = color
    }

    public func resize(size: CGSize) {
        self.size = size
    }

    public func executeCommands() {
        guard isDrawing else { return }
        executedCommandCount += 1
    }

    public func pushClip(rect: CGRect) {
        guard isDrawing else { return }
        executedCommandCount += 1
    }

    public func popClip() {
        guard isDrawing else { return }
        executedCommandCount += 1
    }

    public func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor) {
        guard isDrawing else { return }
        executedCommandCount += 1
    }
}

/// A concrete Direct2D Native Render Target bridging to C/C++ CDirect2D and COM.
public final class D2DNativeRenderTarget: D2DRenderTargetBackend, @unchecked Sendable {
    private var factory: D2DFactoryRef?
    private var renderTarget: D2DRenderTargetRef?
    public private(set) var size: CGSize
    public private(set) var isDrawing: Bool = false

    public init?(hwnd: UnsafeMutableRawPointer, size: CGSize) {
        self.size = size
        guard let fact = D2DFactoryCreate() else { return nil }
        self.factory = fact

        let d2dSize = D2DSize(width: size.width, height: size.height)
        guard let rt = D2DRenderTargetCreateHwnd(fact, hwnd, d2dSize) else {
            D2DFactoryRelease(fact)
            return nil
        }
        self.renderTarget = rt
    }

    deinit {
        if let rt = renderTarget {
            D2DRenderTargetRelease(rt)
        }
        if let fact = factory {
            D2DFactoryRelease(fact)
        }
    }

    public func beginDraw() {
        guard let rt = renderTarget else { return }
        isDrawing = true
        D2DRenderTargetBeginDraw(rt)
    }

    public func endDraw() -> Bool {
        guard let rt = renderTarget else { return false }
        isDrawing = false
        let hr = D2DRenderTargetEndDraw(rt)
        return hr == 0
    }

    public func clear(color: CGColor) {
        guard let rt = renderTarget else { return }
        D2DRenderTargetClear(rt, color.d2dColor)
    }

    public func resize(size: CGSize) {
        guard let rt = renderTarget else { return }
        self.size = size
        let d2dSize = D2DSize(width: size.width, height: size.height)
        _ = D2DRenderTargetResize(rt, d2dSize)
    }

    public func fillRectangle(_ rect: CGRect, color: CGColor) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        D2DRenderTargetFillRectangle(rt, d2dRect, color.d2dColor)
    }

    public func drawRectangle(_ rect: CGRect, color: CGColor, strokeWidth: Double) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        D2DRenderTargetDrawRectangle(rt, d2dRect, color.d2dColor, strokeWidth)
    }

    public func fillRoundedRectangle(_ rect: CGRect, cornerRadius: Double, color: CGColor) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        let d2dRounded = D2DRoundedRect(rect: d2dRect, radiusX: cornerRadius, radiusY: cornerRadius)
        D2DRenderTargetFillRoundedRectangle(rt, d2dRounded, color.d2dColor)
    }

    public func drawRoundedRectangle(_ rect: CGRect, cornerRadius: Double, color: CGColor, strokeWidth: Double) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        let d2dRounded = D2DRoundedRect(rect: d2dRect, radiusX: cornerRadius, radiusY: cornerRadius)
        D2DRenderTargetDrawRoundedRectangle(rt, d2dRounded, color.d2dColor, strokeWidth)
    }

    public func fillEllipse(in rect: CGRect, color: CGColor) {
        guard let rt = renderTarget else { return }
        let center = D2DPoint(x: rect.origin.x + rect.size.width / 2.0, y: rect.origin.y + rect.size.height / 2.0)
        let d2dEllipse = D2DEllipse(point: center, radiusX: rect.size.width / 2.0, radiusY: rect.size.height / 2.0)
        D2DRenderTargetFillEllipse(rt, d2dEllipse, color.d2dColor)
    }

    public func drawEllipse(in rect: CGRect, color: CGColor, strokeWidth: Double) {
        guard let rt = renderTarget else { return }
        let center = D2DPoint(x: rect.origin.x + rect.size.width / 2.0, y: rect.origin.y + rect.size.height / 2.0)
        let d2dEllipse = D2DEllipse(point: center, radiusX: rect.size.width / 2.0, radiusY: rect.size.height / 2.0)
        D2DRenderTargetDrawEllipse(rt, d2dEllipse, color.d2dColor, strokeWidth)
    }

    public func pushClip(rect: CGRect) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        D2DRenderTargetPushAxisAlignedClip(rt, d2dRect)
    }

    public func popClip() {
        guard let rt = renderTarget else { return }
        D2DRenderTargetPopAxisAlignedClip(rt)
    }

    public func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        let sPt = D2DPoint(x: startPoint.x, y: startPoint.y)
        let ePt = D2DPoint(x: endPoint.x, y: endPoint.y)
        D2DRenderTargetFillLinearGradient(rt, d2dRect, sPt, ePt, startColor.d2dColor, endColor.d2dColor)
    }

    public func executeCommands() {
        // Darwin host execution hook
    }
}
#else
// On Windows / Non-Darwin: Pure Swift definitions backed by Direct2D
#if canImport(WinSDK)
import WinSDK
#endif
import CDirect2D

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

    public var d2dColor: D2DColor {
        D2DColor(r: self.red, g: self.green, b: self.blue, a: self.alpha)
    }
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
public final class CGPath: Equatable, @unchecked Sendable {
    public static func == (lhs: CGPath, rhs: CGPath) -> Bool {
        lhs.elements == rhs.elements
    }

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
        drawingCommands.append(.fillEllipse(rect, fillColor, alpha))
    }

    public func strokeEllipse(in rect: CGRect) {
        drawingCommands.append(.strokeEllipse(rect, strokeColor, lineWidth, alpha))
    }

    // MARK: - Direct2D Drawing Commands Recording & Hardware Rasterizer
    
    public enum DrawingCommand: Sendable, Equatable {
        case fillRect(CGRect, CGColor, Double)
        case strokeRect(CGRect, CGColor, Double, Double)
        case fillRoundedRect(CGRect, Double, Double, CGColor, Double)
        case fillEllipse(CGRect, CGColor, Double)
        case strokeEllipse(CGRect, CGColor, Double, Double)
        case fillPath(CGPath, CGColor, Double)
        case strokePath(CGPath, CGColor, Double, Double)
        case drawText(String, CGRect, String, Double, CGColor)
    }

    public private(set) var drawingCommands: [DrawingCommand] = []

    public func clearCommands() {
        drawingCommands.removeAll(keepingCapacity: true)
    }

    public func fillRoundedRect(in rect: CGRect, cornerRadius: Double) {
        drawingCommands.append(.fillRoundedRect(rect, cornerRadius, cornerRadius, fillColor, alpha))
    }

    public func showTextAtPoint(x: Double, y: Double, text: String, fontName: String = "Segoe UI Variable", fontSize: Double = 16.0) {
        let textRect = CGRect(x: x, y: y, width: Double(text.count) * (fontSize * 0.52), height: fontSize * 1.2)
        drawingCommands.append(.drawText(text, textRect, fontName, fontSize, fillColor))
    }

    /// Associated hardware or memory rasterizer target (`ID2D1RenderTarget` abstraction).
    public weak var renderTarget: (any D2DRenderTargetBackend)?

    public init(bounds: CGRect, renderTarget: (any D2DRenderTargetBackend)? = nil) {
        self.bounds = bounds
        self.renderTarget = renderTarget
    }

    /// Flushes all recorded graphics commands to the target Direct2D hardware render target.
    public func flush() {
        if let target = renderTarget {
            target.execute(commands: drawingCommands)
            clearCommands()
        }
        #if canImport(WinSDK)
        // Native Windows: Direct2D hardware flush via ID2D1RenderTarget / ID2D1DeviceContext
        #endif
    }
}

// MARK: - Direct2D Hardware Rasterizer Backend Protocol

/// Protocol defining the hardware rendering operations executed by Direct2D on Windows.
public protocol D2DRenderTargetBackend: AnyObject, Sendable {
    func beginDraw()
    func endDraw() -> Bool
    func clear(color: CGColor)
    func resize(size: CGSize)
    func execute(commands: [CGContext.DrawingCommand])
    func executeCommands()
}

extension D2DRenderTargetBackend {
    public func executeCommands() {}
}

/// A software / virtual rasterizer simulating Direct2D GPU rasterization on host systems.
public final class D2DVirtualRenderTarget: D2DRenderTargetBackend, @unchecked Sendable {
    public private(set) var size: CGSize
    public private(set) var isDrawing: Bool = false
    public private(set) var executedCommandCount: Int = 0
    public private(set) var lastClearColor: CGColor?

    public init(size: CGSize) {
        self.size = size
    }

    public func beginDraw() {
        isDrawing = true
        executedCommandCount = 0
    }

    public func endDraw() -> Bool {
        isDrawing = false
        return true
    }

    public func clear(color: CGColor) {
        lastClearColor = color
    }

    public func resize(size: CGSize) {
        self.size = size
    }

    public func execute(commands: [CGContext.DrawingCommand]) {
        guard isDrawing else { return }
        executedCommandCount += commands.count
    }

    public func executeCommands() {
        guard isDrawing else { return }
        executedCommandCount += 1
    }

    public func pushClip(rect: CGRect) {
        guard isDrawing else { return }
        executedCommandCount += 1
    }

    public func popClip() {
        guard isDrawing else { return }
        executedCommandCount += 1
    }

    public func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor) {
        guard isDrawing else { return }
        executedCommandCount += 1
    }
}

/// A concrete Direct2D Native Render Target bridging to C/C++ CDirect2D and COM.
public final class D2DNativeRenderTarget: D2DRenderTargetBackend, @unchecked Sendable {
    private var factory: D2DFactoryRef?
    private var renderTarget: D2DRenderTargetRef?
    public private(set) var size: CGSize
    public private(set) var isDrawing: Bool = false

    public init?(hwnd: UnsafeMutableRawPointer, size: CGSize) {
        self.size = size
        guard let fact = D2DFactoryCreate() else { return nil }
        self.factory = fact

        let d2dSize = D2DSize(width: size.width, height: size.height)
        guard let rt = D2DRenderTargetCreateHwnd(fact, hwnd, d2dSize) else {
            D2DFactoryRelease(fact)
            return nil
        }
        self.renderTarget = rt
    }

    deinit {
        if let rt = renderTarget {
            D2DRenderTargetRelease(rt)
        }
        if let fact = factory {
            D2DFactoryRelease(fact)
        }
    }

    public func beginDraw() {
        guard let rt = renderTarget else { return }
        isDrawing = true
        D2DRenderTargetBeginDraw(rt)
    }

    public func endDraw() -> Bool {
        guard let rt = renderTarget else { return false }
        isDrawing = false
        let hr = D2DRenderTargetEndDraw(rt)
        return hr == 0
    }

    public func clear(color: CGColor) {
        guard let rt = renderTarget else { return }
        D2DRenderTargetClear(rt, color.d2dColor)
    }

    public func resize(size: CGSize) {
        guard let rt = renderTarget else { return }
        self.size = size
        let d2dSize = D2DSize(width: size.width, height: size.height)
        _ = D2DRenderTargetResize(rt, d2dSize)
    }

    public func fillRectangle(_ rect: CGRect, color: CGColor) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        D2DRenderTargetFillRectangle(rt, d2dRect, color.d2dColor)
    }

    public func drawRectangle(_ rect: CGRect, color: CGColor, strokeWidth: Double) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        D2DRenderTargetDrawRectangle(rt, d2dRect, color.d2dColor, strokeWidth)
    }

    public func fillRoundedRectangle(_ rect: CGRect, cornerRadius: Double, color: CGColor) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        let d2dRounded = D2DRoundedRect(rect: d2dRect, radiusX: cornerRadius, radiusY: cornerRadius)
        D2DRenderTargetFillRoundedRectangle(rt, d2dRounded, color.d2dColor)
    }

    public func drawRoundedRectangle(_ rect: CGRect, cornerRadius: Double, color: CGColor, strokeWidth: Double) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        let d2dRounded = D2DRoundedRect(rect: d2dRect, radiusX: cornerRadius, radiusY: cornerRadius)
        D2DRenderTargetDrawRoundedRectangle(rt, d2dRounded, color.d2dColor, strokeWidth)
    }

    public func fillEllipse(in rect: CGRect, color: CGColor) {
        guard let rt = renderTarget else { return }
        let center = D2DPoint(x: rect.origin.x + rect.size.width / 2.0, y: rect.origin.y + rect.size.height / 2.0)
        let d2dEllipse = D2DEllipse(point: center, radiusX: rect.size.width / 2.0, radiusY: rect.size.height / 2.0)
        D2DRenderTargetFillEllipse(rt, d2dEllipse, color.d2dColor)
    }

    public func drawEllipse(in rect: CGRect, color: CGColor, strokeWidth: Double) {
        guard let rt = renderTarget else { return }
        let center = D2DPoint(x: rect.origin.x + rect.size.width / 2.0, y: rect.origin.y + rect.size.height / 2.0)
        let d2dEllipse = D2DEllipse(point: center, radiusX: rect.size.width / 2.0, radiusY: rect.size.height / 2.0)
        D2DRenderTargetDrawEllipse(rt, d2dEllipse, color.d2dColor, strokeWidth)
    }

    public func pushClip(rect: CGRect) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        D2DRenderTargetPushAxisAlignedClip(rt, d2dRect)
    }

    public func popClip() {
        guard let rt = renderTarget else { return }
        D2DRenderTargetPopAxisAlignedClip(rt)
    }

    public func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor) {
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        let sPt = D2DPoint(x: startPoint.x, y: startPoint.y)
        let ePt = D2DPoint(x: endPoint.x, y: endPoint.y)
        D2DRenderTargetFillLinearGradient(rt, d2dRect, sPt, ePt, startColor.d2dColor, endColor.d2dColor)
    }

    public func executeCommands() {
        // Direct2D commands execution hook
    }

    public func execute(commands: [CGContext.DrawingCommand]) {
        guard let rt = renderTarget, isDrawing else { return }
        for command in commands {
            switch command {
            case .fillRect(let rect, let color, let alpha):
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
                D2DRenderTargetFillRectangle(rt, d2dRect, d2dCol)

            case .strokeRect(let rect, let color, let strokeWidth, let alpha):
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
                D2DRenderTargetDrawRectangle(rt, d2dRect, d2dCol, strokeWidth)

            case .fillRoundedRect(let rect, let rx, let ry, let color, let alpha):
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
                let d2dRounded = D2DRoundedRect(rect: d2dRect, radiusX: rx, radiusY: ry)
                D2DRenderTargetFillRoundedRectangle(rt, d2dRounded, d2dCol)

            case .fillEllipse(let rect, let color, let alpha):
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                let center = D2DPoint(x: rect.origin.x + rect.size.width / 2.0, y: rect.origin.y + rect.size.height / 2.0)
                let d2dEllipse = D2DEllipse(point: center, radiusX: rect.size.width / 2.0, radiusY: rect.size.height / 2.0)
                D2DRenderTargetFillEllipse(rt, d2dEllipse, d2dCol)

            case .strokeEllipse(let rect, let color, let strokeWidth, let alpha):
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                let center = D2DPoint(x: rect.origin.x + rect.size.width / 2.0, y: rect.origin.y + rect.size.height / 2.0)
                let d2dEllipse = D2DEllipse(point: center, radiusX: rect.size.width / 2.0, radiusY: rect.size.height / 2.0)
                D2DRenderTargetDrawEllipse(rt, d2dEllipse, d2dCol, strokeWidth)

            case .fillPath(let path, let color, let alpha):
                guard let fact = factory,
                      let pathGeo = D2DPathGeometryCreate(fact),
                      let sink = D2DPathGeometryOpen(pathGeo) else { continue }

                var isFigureOpen = false
                for element in path.elements {
                    switch element {
                    case .moveToPoint(let pt):
                        if isFigureOpen {
                            D2DGeometrySinkEndFigure(sink, false)
                        }
                        D2DGeometrySinkBeginFigure(sink, D2DPoint(x: pt.x, y: pt.y), true)
                        isFigureOpen = true
                    case .addLineToPoint(let pt):
                        if isFigureOpen {
                            D2DGeometrySinkAddLine(sink, D2DPoint(x: pt.x, y: pt.y))
                        }
                    case .addQuadCurveToPoint(let control, let pt):
                        if isFigureOpen {
                            let p1 = D2DPoint(x: control.x, y: control.y)
                            let p2 = D2DPoint(x: control.x, y: control.y)
                            let p3 = D2DPoint(x: pt.x, y: pt.y)
                            D2DGeometrySinkAddBezier(sink, p1, p2, p3)
                        }
                    case .addCurveToPoint(let control1, let control2, let pt):
                        if isFigureOpen {
                            let p1 = D2DPoint(x: control1.x, y: control1.y)
                            let p2 = D2DPoint(x: control2.x, y: control2.y)
                            let p3 = D2DPoint(x: pt.x, y: pt.y)
                            D2DGeometrySinkAddBezier(sink, p1, p2, p3)
                        }
                    case .closeSubpath:
                        if isFigureOpen {
                            D2DGeometrySinkEndFigure(sink, true)
                            isFigureOpen = false
                        }
                    }
                }
                if isFigureOpen {
                    D2DGeometrySinkEndFigure(sink, false)
                }
                D2DGeometrySinkClose(sink)
                D2DGeometrySinkRelease(sink)

                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                D2DRenderTargetFillGeometry(rt, pathGeo, d2dCol)
                D2DGeometryRelease(pathGeo)

            case .strokePath(let path, let color, let strokeWidth, let alpha):
                guard let fact = factory,
                      let pathGeo = D2DPathGeometryCreate(fact),
                      let sink = D2DPathGeometryOpen(pathGeo) else { continue }

                var isFigureOpen = false
                for element in path.elements {
                    switch element {
                    case .moveToPoint(let pt):
                        if isFigureOpen {
                            D2DGeometrySinkEndFigure(sink, false)
                        }
                        D2DGeometrySinkBeginFigure(sink, D2DPoint(x: pt.x, y: pt.y), false)
                        isFigureOpen = true
                    case .addLineToPoint(let pt):
                        if isFigureOpen {
                            D2DGeometrySinkAddLine(sink, D2DPoint(x: pt.x, y: pt.y))
                        }
                    case .addQuadCurveToPoint(let control, let pt):
                        if isFigureOpen {
                            let p1 = D2DPoint(x: control.x, y: control.y)
                            let p2 = D2DPoint(x: control.x, y: control.y)
                            let p3 = D2DPoint(x: pt.x, y: pt.y)
                            D2DGeometrySinkAddBezier(sink, p1, p2, p3)
                        }
                    case .addCurveToPoint(let control1, let control2, let pt):
                        if isFigureOpen {
                            let p1 = D2DPoint(x: control1.x, y: control1.y)
                            let p2 = D2DPoint(x: control2.x, y: control2.y)
                            let p3 = D2DPoint(x: pt.x, y: pt.y)
                            D2DGeometrySinkAddBezier(sink, p1, p2, p3)
                        }
                    case .closeSubpath:
                        if isFigureOpen {
                            D2DGeometrySinkEndFigure(sink, true)
                            isFigureOpen = false
                        }
                    }
                }
                if isFigureOpen {
                    D2DGeometrySinkEndFigure(sink, false)
                }
                D2DGeometrySinkClose(sink)
                D2DGeometrySinkRelease(sink)

                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                D2DRenderTargetDrawGeometry(rt, pathGeo, d2dCol, strokeWidth)
                D2DGeometryRelease(pathGeo)

            case .drawText(let text, let rect, let fontName, let fontSize, let color):
                let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
                let d2dColor = color.d2dColor
                text.withCString(encodedAs: UTF16.self) { textPtr in
                    fontName.withCString(encodedAs: UTF16.self) { fontPtr in
                        D2DRenderTargetDrawText(
                            rt,
                            textPtr,
                            UInt32(text.utf16.count),
                            fontPtr,
                            Float(fontSize),
                            d2dRect,
                            d2dColor
                        )
                    }
                }
            }
        }
    }
}
#endif
