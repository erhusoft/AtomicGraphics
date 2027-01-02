// What the rectangles of Core Graphics do besides holding their numbers, with the names of Apple.
// On Windows, Foundation.CGRect already provides these operations.
#if !os(Windows)
extension CGRect {
    /// The rectangle that is nowhere, which is what two that do not touch have in common.
    public static let null = CGRect(x: .infinity, y: .infinity, width: 0, height: 0)

    public var isNull: Bool { origin.x == .infinity || origin.y == .infinity }

    public var isEmpty: Bool { isNull || size.width == 0 || size.height == 0 }

    /// The same rectangle, without a negative size.
    public var standardized: CGRect {
        CGRect(x: min(origin.x, origin.x + size.width), y: min(origin.y, origin.y + size.height),
                              width: abs(size.width), height: abs(size.height))
    }

    public func offsetBy(dx: Double, dy: Double) -> CGRect {
        isNull ? self : CGRect(x: origin.x + dx, y: origin.y + dy, width: size.width, height: size.height)
    }

    /// The smallest rectangle with both inside.
    public func union(_ other: CGRect) -> CGRect {
        if isNull { return other }
        if other.isNull { return self }
        let (a, b) = (standardized, other.standardized)
        let (x, y) = (min(a.minX, b.minX), min(a.minY, b.minY))
        return CGRect(x: x, y: y, width: max(a.maxX, b.maxX) - x, height: max(a.maxY, b.maxY) - y)
    }

    /// What is inside of both, or ``null`` if they do not touch.
    public func intersection(_ other: CGRect) -> CGRect {
        if isNull || other.isNull { return .null }
        let (a, b) = (standardized, other.standardized)
        let (x, y) = (max(a.minX, b.minX), max(a.minY, b.minY))
        let (width, height) = (min(a.maxX, b.maxX) - x, min(a.maxY, b.maxY) - y)
        return width < 0 || height < 0 ? .null : CGRect(x: x, y: y, width: width, height: height)
    }

    public func intersects(_ other: CGRect) -> Bool { !intersection(other).isEmpty }

    public func contains(_ other: CGRect) -> Bool { !other.isNull && union(other) == standardized }
}
#endif
