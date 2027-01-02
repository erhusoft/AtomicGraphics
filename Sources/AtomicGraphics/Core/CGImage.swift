// The images of Core Graphics with Apple's names, where there is no Core Graphics. Only pixels of four bytes are known
// here: red, green, blue and alpha in any of the orders of Core Graphics.
#if !canImport(CoreGraphics)
import Foundation

/// Bytes, as Core Graphics takes them (`CoreFoundation.CFData`). Here they are those of Foundation.
public typealias CFData = Data

/// Interpolation quality when scaling drawn images (`CoreGraphics.CGInterpolationQuality`).
public enum CGInterpolationQuality: Int32, Sendable {
    case `default` = 0
    case none = 1
    case low = 2
    case high = 3
    case medium = 4
}

/// Where the bytes of an image come from (`CoreGraphics.CGDataProvider`).
public final class CGDataProvider: @unchecked Sendable {
    /// The bytes (`CoreGraphics.CGDataProvider.data`).
    public let data: CFData?

    /// Bytes that are already there (`CoreGraphics.CGDataProvider.init(data:)`).
    public init?(data: CFData) { self.data = data }
}

/// Where the alpha of a pixel is, and whether the colors are already multiplied by it (`CoreGraphics.CGImageAlphaInfo`).
public enum CGImageAlphaInfo: UInt32, Sendable {
    case none = 0
    case premultipliedLast = 1
    case premultipliedFirst = 2
    case last = 3
    case first = 4
    case noneSkipLast = 5
    case noneSkipFirst = 6
    case alphaOnly = 7
}

/// How the bytes of a pixel are laid out (`CoreGraphics.CGBitmapInfo`).
public struct CGBitmapInfo: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let alphaInfoMask = CGBitmapInfo(rawValue: 0x1F)
    public static let floatInfoMask = CGBitmapInfo(rawValue: 0xF00)
    public static let floatComponents = CGBitmapInfo(rawValue: 1 << 8)
    public static let byteOrderMask = CGBitmapInfo(rawValue: 0x7000)
    public static let byteOrder16Little = CGBitmapInfo(rawValue: 1 << 12)
    public static let byteOrder32Little = CGBitmapInfo(rawValue: 2 << 12)
    public static let byteOrder16Big = CGBitmapInfo(rawValue: 3 << 12)
    public static let byteOrder32Big = CGBitmapInfo(rawValue: 4 << 12)
}

/// Pixels in rows, the first at the top (`CoreGraphics.CGImage`).
public final class CGImage: @unchecked Sendable {
    public let width: Int
    public let height: Int
    public let bitsPerComponent: Int
    public let bitsPerPixel: Int
    public let bytesPerRow: Int
    public let colorSpace: CGColorSpace?
    public let bitmapInfo: CGBitmapInfo
    public let dataProvider: CGDataProvider?
    public let shouldInterpolate: Bool
    public let renderingIntent: CGColorRenderingIntent

    /// Where the alpha of a pixel is (`CoreGraphics.CGImage.alphaInfo`).
    public var alphaInfo: CGImageAlphaInfo {
        CGImageAlphaInfo(rawValue: bitmapInfo.rawValue & CGBitmapInfo.alphaInfoMask.rawValue) ?? .none
    }

    /// An image of the bytes of `provider` (`CoreGraphics.CGImage.init(width:height:bitsPerComponent:bitsPerPixel:bytesPerRow:space:bitmapInfo:provider:decode:shouldInterpolate:intent:)`).
    /// There is none for pixels that are not of four bytes, or for bytes that are too few.
    public init?(width: Int, height: Int, bitsPerComponent: Int, bitsPerPixel: Int, bytesPerRow: Int, space: CGColorSpace,
                 bitmapInfo: CGBitmapInfo, provider: CGDataProvider, decode: UnsafePointer<CGFloat>?,
                 shouldInterpolate: Bool, intent: CGColorRenderingIntent) {
        let alpha = CGImageAlphaInfo(rawValue: bitmapInfo.rawValue & CGBitmapInfo.alphaInfoMask.rawValue)
        guard width > 0, height > 0, bitsPerComponent == 8, bitsPerPixel == 32, bytesPerRow >= width * 4,
              let alpha, alpha != .none, alpha != .alphaOnly, !bitmapInfo.contains(.floatComponents),
              let data = provider.data, data.count >= bytesPerRow * (height - 1) + width * 4
        else { return nil }
        self.width = width
        self.height = height
        self.bitsPerComponent = bitsPerComponent
        self.bitsPerPixel = bitsPerPixel
        self.bytesPerRow = bytesPerRow
        self.colorSpace = space
        self.bitmapInfo = bitmapInfo
        self.dataProvider = provider
        self.shouldInterpolate = shouldInterpolate
        self.renderingIntent = intent
    }

    /// The pixels as red, green, blue and alpha, not multiplied by it, row after row from the top. Not of Apple: what
    /// the backends draw.
    public var _straightRGBA: [UInt8] {
        guard let data = dataProvider?.data else { return [] }
        let isLittle = bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue == CGBitmapInfo.byteOrder32Little.rawValue
        let alpha = alphaInfo
        let isAlphaFirst = alpha == .premultipliedFirst || alpha == .first || alpha == .noneSkipFirst
        let hasAlpha = alpha != .noneSkipLast && alpha != .noneSkipFirst
        let isPremultiplied = alpha == .premultipliedLast || alpha == .premultipliedFirst
        // Where red, green, blue and alpha are among the four bytes.
        var order = isAlphaFirst ? [1, 2, 3, 0] : [0, 1, 2, 3]
        if isLittle { order = order.map { 3 - $0 } }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for row in 0..<height {
                for column in 0..<width {
                    let from = row * bytesPerRow + column * 4, to = (row * width + column) * 4
                    let a = hasAlpha ? bytes[from + order[3]] : 255
                    for channel in 0..<3 {
                        let value = bytes[from + order[channel]]
                        pixels[to + channel] = isPremultiplied && a < 255
                            ? (a == 0 ? 0 : UInt8(min(255, (Int(value) * 255 + Int(a) / 2) / Int(a))))
                            : value
                    }
                    pixels[to + 3] = a
                }
            }
        }
        return pixels
    }
}
#endif
