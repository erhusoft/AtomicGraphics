#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension CGAffineTransform {
    #if canImport(CoreGraphics)
    public typealias PlatformValue = CoreGraphics.CGAffineTransform
    #else
    public typealias PlatformValue = CGAffineTransform
    #endif

    public init(platformValue value: PlatformValue) {
        self.init(a: Double(value.a), b: Double(value.b), c: Double(value.c), d: Double(value.d),
                  tx: Double(value.tx), ty: Double(value.ty))
    }

    public var platformValue: PlatformValue {
        PlatformValue(a: a, b: b, c: c, d: d, tx: tx, ty: ty)
    }
}

extension CGLineCap {
    #if canImport(CoreGraphics)
    public typealias PlatformValue = CoreGraphics.CGLineCap
    #else
    public typealias PlatformValue = CGLineCap
    #endif

    public init(platformValue value: PlatformValue) {
        self = Self(rawValue: value.rawValue) ?? .butt
    }

    public var platformValue: PlatformValue {
        PlatformValue(rawValue: rawValue) ?? .butt
    }
}

extension CGLineJoin {
    #if canImport(CoreGraphics)
    public typealias PlatformValue = CoreGraphics.CGLineJoin
    #else
    public typealias PlatformValue = CGLineJoin
    #endif

    public init(platformValue value: PlatformValue) {
        self = Self(rawValue: value.rawValue) ?? .miter
    }

    public var platformValue: PlatformValue {
        PlatformValue(rawValue: rawValue) ?? .miter
    }
}
