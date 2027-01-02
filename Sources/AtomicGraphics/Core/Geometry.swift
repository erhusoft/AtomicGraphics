#if os(Windows)
@_exported import Foundation
#else
import Foundation
#endif

#if os(Windows)
public typealias CGFloat = Foundation.CGFloat
public typealias CGPoint = Foundation.CGPoint
public typealias CGSize = Foundation.CGSize
public typealias CGRect = Foundation.CGRect

extension CGPoint {
    /// The horizontal and vertical displacement from another point.
    public func translation(from origin: CGPoint) -> CGSize {
        CGSize(width: x - origin.x, height: y - origin.y)
    }

    /// The squared distance between this point and another point.
    public func squaredDistance(to other: CGPoint) -> Double {
        let delta = translation(from: other)
        let dx = Double(delta.width)
        let dy = Double(delta.height)
        return dx * dx + dy * dy
    }

    /// Returns the point after applying an affine transform.
    public func applying(_ transform: CGAffineTransform) -> CGPoint {
        let px = Double(x)
        let py = Double(y)
        return CGPoint(
            x: transform.a * px + transform.c * py + transform.tx,
            y: transform.b * px + transform.d * py + transform.ty
        )
    }
}

extension CGRect {
    /// The square centered within this rectangle with a side equal to its shorter dimension.
    public var centeredSquare: CGRect {
        let side = min(size.width, size.height)
        return CGRect(
            x: origin.x + (size.width - side) / 2,
            y: origin.y + (size.height - side) / 2,
            width: side,
            height: side
        )
    }
}
#else
public typealias CGFloat = Double

public struct CGPoint: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    /// The origin, as the `CGPoint()` of CoreGraphics.
    public init() { self.init(x: 0, y: 0) }

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = CGPoint(x: 0, y: 0)

    /// The horizontal and vertical displacement from another point.
    public func translation(from origin: CGPoint) -> CGSize {
        CGSize(width: x - origin.x, height: y - origin.y)
    }

    /// The squared distance between this point and another point.
    public func squaredDistance(to other: CGPoint) -> Double {
        let delta = translation(from: other)
        return delta.width * delta.width + delta.height * delta.height
    }

    /// Returns the point after applying an affine transform.
    public func applying(_ transform: CGAffineTransform) -> CGPoint {
        CGPoint(x: transform.a * x + transform.c * y + transform.tx,
                y: transform.b * x + transform.d * y + transform.ty)
    }
}

public struct CGSize: Equatable, Hashable, Sendable {
    public var width: Double
    public var height: Double

    /// No size, as the `CGSize()` of CoreGraphics.
    public init() { self.init(width: 0, height: 0) }

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    public static let zero = CGSize(width: 0, height: 0)
}
#endif

public struct CGVector: Equatable, Hashable, Sendable {
    public var dx: Double
    public var dy: Double

    /// No length, as the `CGVector()` of CoreGraphics.
    public init() { self.init(dx: 0, dy: 0) }

    public init(dx: Double, dy: Double) {
        self.dx = dx
        self.dy = dy
    }

    public static let zero = CGVector(dx: 0, dy: 0)
}

#if !os(Windows)
public struct CGRect: Equatable, Hashable, Sendable {
    public var origin: CGPoint
    public var size: CGSize

    /// An empty rectangle at the origin, as the `CGRect()` of CoreGraphics.
    public init() { self.init(x: 0, y: 0, width: 0, height: 0) }

    public init(origin: CGPoint, size: CGSize) {
        self.origin = origin
        self.size = size
    }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.init(origin: CGPoint(x: x, y: y), size: CGSize(width: width, height: height))
    }

    public static let zero = CGRect(origin: .zero, size: .zero)

    public var minX: Double { origin.x }
    public var minY: Double { origin.y }
    public var midX: Double { origin.x + size.width / 2.0 }
    public var midY: Double { origin.y + size.height / 2.0 }
    public var maxX: Double { origin.x + size.width }
    public var maxY: Double { origin.y + size.height }
    public var width: Double { size.width }
    public var height: Double { size.height }

    /// The square centered within this rectangle with a side equal to its shorter dimension.
    public var centeredSquare: CGRect {
        let side = min(size.width, size.height)
        return CGRect(x: origin.x + (size.width - side) / 2,
                      y: origin.y + (size.height - side) / 2,
                      width: side, height: side)
    }

    /// Moves the origin by the insets and clamps each resulting dimension to zero.
    public func insetBy(dx: Double, dy: Double) -> CGRect {
        CGRect(x: origin.x + dx, y: origin.y + dy,
               width: max(0, size.width - 2 * dx), height: max(0, size.height - 2 * dy))
    }

    public func contains(_ point: CGPoint) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }
}
#endif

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

    /// Whether this transform leaves points unchanged (`CoreGraphics.CGAffineTransform.isIdentity`).
    public var isIdentity: Bool {
        a == 1 && b == 0 && c == 0 && d == 1 && tx == 0 && ty == 0
    }

    internal var isAxisAligned: Bool {
        b == 0 && c == 0
    }

    internal var strokeScale: Double {
        if isIdentity { return 1.0 }
        let det = abs(a * d - b * c)
        return det > 0 ? det.squareRoot() : 0.0
    }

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

    /// Applies a translation in the transform's local coordinates.
    public func translatedBy(x: Double, y: Double) -> CGAffineTransform {
        CGAffineTransform(a: a, b: b, c: c, d: d,
                          tx: tx + a * x + c * y, ty: ty + b * x + d * y)
    }

    /// Applies a scale in the transform's local coordinates.
    public func scaledBy(x: Double, y: Double) -> CGAffineTransform {
        CGAffineTransform(a: a * x, b: b * x, c: c * y, d: d * y, tx: tx, ty: ty)
    }

    /// Applies a rotation in radians in the transform's local coordinates.
    public func rotated(by angle: Double) -> CGAffineTransform {
        let cosine = cos(angle)
        let sine = sin(angle)
        return CGAffineTransform(a: a * cosine + c * sine, b: b * cosine + d * sine,
                                 c: c * cosine - a * sine, d: d * cosine - b * sine,
                                 tx: tx, ty: ty)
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
