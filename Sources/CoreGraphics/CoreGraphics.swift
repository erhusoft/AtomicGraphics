#if canImport(Darwin)
import Foundation
@_exported import struct Foundation.CGPoint
@_exported import struct Foundation.CGSize
@_exported import struct Foundation.CGRect
@_exported import struct Foundation.CGAffineTransform
@_exported import class CoreGraphics.CGContext
@_exported import class CoreGraphics.CGPath
@_exported import class CoreGraphics.CGColor
#else
// On Windows / Non-Darwin: Pure Swift definitions backed by Direct2D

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
}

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

/// Abstract drawing context, mapped to `ID2D1RenderTarget` on Windows.
public final class CGContext: @unchecked Sendable {
    public private(set) var bounds: CGRect

    public init(bounds: CGRect) {
        self.bounds = bounds
    }

    public func setFillColor(_ color: CGColor) {
        // Direct2D brush set
    }

    public func setStrokeColor(_ color: CGColor) {
        // Direct2D stroke brush set
    }

    public func fill(_ rect: CGRect) {
        // ID2D1RenderTarget::FillRectangle
    }

    public func stroke(_ rect: CGRect, width: Double = 1.0) {
        // ID2D1RenderTarget::DrawRectangle
    }
}
#endif
