// The path of Core Graphics read and written as Apple's is: element by element, and with a mutable kind.
#if os(Windows)
import Foundation
#endif

/// A path that is made by adding to it (`CoreGraphics.CGMutablePath`).
public final class CGMutablePath: CGPath, @unchecked Sendable {}

/// What an element of a path does (`CoreGraphics.CGPathElementType`).
public enum CGPathElementType: Int32, Sendable {
    case moveToPoint = 0
    case addLineToPoint = 1
    case addQuadCurveToPoint = 2
    case addCurveToPoint = 3
    case closeSubpath = 4
}

/// An element of a path, with its points: the controls first and then the end (`CoreGraphics.CGPathElement`).
public struct CGPathElement {
    public var type: CGPathElementType
    public var points: UnsafeMutablePointer<CGPoint>

    public init(type: CGPathElementType, points: UnsafeMutablePointer<CGPoint>) {
        self.type = type
        self.points = points
    }
}

/// Which points are inside of a path that crosses itself (`CoreGraphics.CGPathFillRule`).
public enum CGPathFillRule: Int, Sendable {
    /// Those around which the path turns a number of times that is not zero.
    case winding = 0
    /// Those that a line to far away crosses an odd number of times.
    case evenOdd = 1
}

extension CGPath {
    /// Whether the path has no elements (`CoreGraphics.CGPath.isEmpty`).
    public var isEmpty: Bool { elements.isEmpty }

    /// Hands each element of the path to `block`, in order (`CoreGraphics.CGPath.applyWithBlock(_:)`). The points are
    /// only valid during the call.
    public func applyWithBlock(_ block: (UnsafePointer<CGPathElement>) -> Void) {
        let points = UnsafeMutablePointer<CGPoint>.allocate(capacity: 3)
        defer { points.deallocate() }
        for element in elements {
            let type: CGPathElementType
            switch element {
            case let .moveToPoint(p): type = .moveToPoint; points[0] = p
            case let .addLineToPoint(p): type = .addLineToPoint; points[0] = p
            case let .addQuadCurveToPoint(control, p): type = .addQuadCurveToPoint; points[0] = control; points[1] = p
            case let .addCurveToPoint(a, b, p): type = .addCurveToPoint; points[0] = a; points[1] = b; points[2] = p
            case .closeSubpath: type = .closeSubpath
            }
            var item = CGPathElement(type: type, points: points)
            withUnsafePointer(to: &item) { block($0) }
        }
    }
}
