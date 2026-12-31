// The colors of Core Graphics with Apple's names, where there is no Core Graphics. The colors here are those of sRGB:
// the spaces known are sRGB and extended sRGB.
#if !canImport(CoreGraphics)
import Foundation

/// A space of colors (`CoreGraphics.CGColorSpace`).
public final class CGColorSpace: Equatable, Hashable, @unchecked Sendable {
    /// The name of sRGB (`CoreGraphics.CGColorSpace.sRGB`).
    public static let sRGB = "kCGColorSpaceSRGB"
    /// The name of sRGB with values past its range (`CoreGraphics.CGColorSpace.extendedSRGB`).
    public static let extendedSRGB = "kCGColorSpaceExtendedSRGB"

    /// The name the space was made with.
    public let name: String?

    /// The space with `name`, if it is one of those known here.
    public init?(name: String) {
        guard name == Self.sRGB || name == Self.extendedSRGB else { return nil }
        self.name = name
    }

    /// What kind of colors the space has (`CoreGraphics.CGColorSpace.model`).
    public var model: CGColorSpaceModel { .rgb }

    /// How many values a color of the space has, without its opacity (`CoreGraphics.CGColorSpace.numberOfComponents`).
    public var numberOfComponents: Int { 3 }

    var isExtended: Bool { name == Self.extendedSRGB }

    public static func == (lhs: CGColorSpace, rhs: CGColorSpace) -> Bool { lhs.name == rhs.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

/// What kind of colors a space has (`CoreGraphics.CGColorSpaceModel`).
public enum CGColorSpaceModel: Int32, Sendable {
    case unknown = -1
    case monochrome = 0
    case rgb = 1
    case cmyk = 2
    case lab = 3
    case deviceN = 4
    case indexed = 5
    case pattern = 6
    case XYZ = 7
}

/// How a color that a space does not have is brought into it (`CoreGraphics.CGColorRenderingIntent`).
public enum CGColorRenderingIntent: Int32, Sendable {
    case defaultIntent = 0
    case absoluteColorimetric = 1
    case relativeColorimetric = 2
    case perceptual = 3
    case saturation = 4
}

extension CGColor {
    /// A color of sRGB, kept to its range (`CoreGraphics.CGColor.init(srgbRed:green:blue:alpha:)`).
    public init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        func clamped(_ value: Double) -> Double { min(max(value, 0), 1) }
        self.init(red: clamped(red), green: clamped(green), blue: clamped(blue), alpha: clamped(alpha))
    }

    /// The space of the color, sRGB (`CoreGraphics.CGColor.colorSpace`). The values of a color made otherwise may be
    /// past its range, as in extended sRGB.
    public var colorSpace: CGColorSpace? { CGColorSpace(name: CGColorSpace.sRGB) }

    /// Red, green, blue and the opacity (`CoreGraphics.CGColor.components`).
    public var components: [CGFloat]? { [red, green, blue, alpha] }

    /// How many values the color has, with its opacity (`CoreGraphics.CGColor.numberOfComponents`).
    public var numberOfComponents: Int { 4 }

    /// The color in `space`; in sRGB it is kept to its range (`CoreGraphics.CGColor.converted(to:intent:options:)`).
    public func converted(to space: CGColorSpace, intent: CGColorRenderingIntent, options: [String: Any]?) -> CGColor? {
        if space.isExtended { return self }
        func clamped(_ value: Double) -> Double { min(max(value, 0), 1) }
        return CGColor(red: clamped(red), green: clamped(green), blue: clamped(blue), alpha: clamped(alpha))
    }

    /// The same color with another opacity (`CoreGraphics.CGColor.copy(alpha:)`).
    public func copy(alpha: CGFloat) -> CGColor? { CGColor(red: red, green: green, blue: blue, alpha: alpha) }
}
#endif
