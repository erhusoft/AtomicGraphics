#if canImport(CoreGraphics) && canImport(AppKit)
import Testing
import CoreGraphics
import WinCoreGraphics

/// Pixel parity between the software rasterizer and native Core Graphics for an axis-aligned filled rectangle on macOS.
///
/// Native Core Graphics uses a bottom-left origin and the rasterizer a top-left one, so the native rectangle is flipped
/// before drawing. A channel may differ by at most `tolerance` to allow for rounding.
@Suite("RasterFillParity")
struct RasterFillParityTests {

    private let width = 20
    private let height = 20
    private let tolerance = 1

    /// Pixels of the software rasterizer, as (alpha, red, green, blue) per pixel, top row first.
    private func softwarePixels(_ command: WinCoreGraphics.CGContext.DrawingCommand) -> [UInt8] {
        let target = SoftwarePixelBufferRenderTarget(width: width, height: height)
        target.clear(color: WinCoreGraphics.CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        target.beginDraw()
        target.execute(commands: [command])
        _ = target.endDraw()
        var bytes: [UInt8] = []
        bytes.reserveCapacity(width * height * 4)
        for pixel in target.pixels {
            bytes.append(UInt8((pixel >> 24) & 0xFF))
            bytes.append(UInt8((pixel >> 16) & 0xFF))
            bytes.append(UInt8((pixel >> 8) & 0xFF))
            bytes.append(UInt8(pixel & 0xFF))
        }
        return bytes
    }

    /// Pixels of native Core Graphics for the same rectangle, drawn in its native coordinates, top row first.
    private func nativePixels(x: Int, y: Int, rectWidth: Int, rectHeight: Int) -> [UInt8] {
        let bytesPerRow = width * 4
        var data = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        data.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: info
            ) else { return }
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            // Flip the top-left rectangle into the bottom-left native space.
            let nativeY = height - (y + rectHeight)
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: x, y: nativeY, width: rectWidth, height: rectHeight))
        }
        // Native colours use sRGB explicitly: CGColor(red:green:blue:) is a generic RGB colour and shifts green by about 0.15.
        // Core Graphics memory starts at the top row of the image, the same order the rasterizer uses.
        return data
    }

    @Test func filledRectangleMatchesNativeCoreGraphicsWithinTolerance() {
        let software = softwarePixels(.fillRect(
            WinCoreGraphics.CGRect(x: 2, y: 2, width: 10, height: 10),
            WinCoreGraphics.CGColor(red: 1, green: 0, blue: 0, alpha: 1),
            1.0
        ))
        let native = nativePixels(x: 2, y: 2, rectWidth: 10, rectHeight: 10)

        #expect(software.count == native.count)
        var mismatches = 0
        for index in 0..<min(software.count, native.count) {
            if abs(Int(software[index]) - Int(native[index])) > tolerance {
                mismatches += 1
            }
        }
        #expect(mismatches == 0)
    }
}
#endif
