#if canImport(CoreGraphics)
import CoreGraphics
#elseif os(Windows)
import Foundation
#endif

/// The scalar type used by public platform geometry APIs.
#if canImport(CoreGraphics)
public typealias PlatformCGFloat = CoreGraphics.CGFloat
#else
public typealias PlatformCGFloat = CGFloat
#endif

extension CGPoint {
    #if canImport(CoreGraphics)
    public typealias PlatformValue = CoreGraphics.CGPoint
    #else
    public typealias PlatformValue = CGPoint
    #endif

    public init(platformValue value: PlatformValue) {
        self.init(x: Double(value.x), y: Double(value.y))
    }

    public var platformValue: PlatformValue { PlatformValue(x: x, y: y) }
}

#if canImport(CoreGraphics)
extension CoreGraphics.CGPoint {
    /// The square of the distance to `other`, as for the points of AtomicGraphics.
    public func squaredDistance(to other: CoreGraphics.CGPoint) -> Double {
        CGPoint(platformValue: self).squaredDistance(to: CGPoint(platformValue: other))
    }
}
#endif

extension CGSize {
    #if canImport(CoreGraphics)
    public typealias PlatformValue = CoreGraphics.CGSize
    #else
    public typealias PlatformValue = CGSize
    #endif

    public init(platformValue value: PlatformValue) {
        self.init(width: Double(value.width), height: Double(value.height))
    }

    public var platformValue: PlatformValue { PlatformValue(width: width, height: height) }
}

extension CGVector {
    #if canImport(CoreGraphics)
    public typealias PlatformValue = CoreGraphics.CGVector
    #else
    public typealias PlatformValue = CGVector
    #endif

    public init(platformValue value: PlatformValue) {
        self.init(dx: Double(value.dx), dy: Double(value.dy))
    }

    public var platformValue: PlatformValue { PlatformValue(dx: dx, dy: dy) }
}

extension CGRect {
    #if canImport(CoreGraphics)
    public typealias PlatformValue = CoreGraphics.CGRect
    #else
    public typealias PlatformValue = CGRect
    #endif

    public init(platformValue value: PlatformValue) {
        self.init(origin: CGPoint(platformValue: value.origin), size: CGSize(platformValue: value.size))
    }

    public var platformValue: PlatformValue {
        PlatformValue(origin: origin.platformValue, size: size.platformValue)
    }
}
