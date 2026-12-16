import Foundation
#if canImport(CDirect2D)
import CDirect2D
#endif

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

    #if canImport(CDirect2D)
    public var d2dColor: D2DColor {
        D2DColor(r: self.red, g: self.green, b: self.blue, a: self.alpha)
    }
    #endif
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
