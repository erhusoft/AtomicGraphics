#if canImport(CoreGraphics)
import Foundation
import CoreGraphics

/// Extracts straight (unpremultiplied) 8-bit RGBA pixels from a macOS `CoreGraphics.CGImage`, row 0 at top.
internal func _extractStraightRGBA(from image: CoreGraphics.CGImage) -> (width: Int, height: Int, rgba: [UInt8])? {
    let width = image.width
    let height = image.height
    guard width > 0, height > 0 else { return nil }
    let bytesPerRow = width * 4
    var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
    guard let colorSpace = CoreGraphics.CGColorSpace(name: CoreGraphics.CGColorSpace.sRGB) else { return nil }
    let bitmapInfo = CoreGraphics.CGImageAlphaInfo.premultipliedLast.rawValue
    let drawn: Bool = buffer.withUnsafeMutableBytes { raw in
        guard let base = raw.baseAddress,
              let ctx = CoreGraphics.CGContext(
                  data: base,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo
              ) else { return false }
        ctx.draw(image, in: CoreGraphics.CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    guard drawn else { return nil }
    // Unpremultiply in place to match AtomicGraphics.CGImage._straightRGBA.
    for i in stride(from: 0, to: buffer.count, by: 4) {
        let a = Int(buffer[i + 3])
        if a == 0 {
            buffer[i] = 0
            buffer[i + 1] = 0
            buffer[i + 2] = 0
        } else if a < 255 {
            buffer[i] = UInt8(min(255, (Int(buffer[i]) * 255 + a / 2) / a))
            buffer[i + 1] = UInt8(min(255, (Int(buffer[i + 1]) * 255 + a / 2) / a))
            buffer[i + 2] = UInt8(min(255, (Int(buffer[i + 2]) * 255 + a / 2) / a))
        }
    }
    return (width, height, buffer)
}
#endif
