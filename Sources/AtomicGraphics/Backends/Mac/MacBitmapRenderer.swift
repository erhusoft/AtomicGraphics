#if os(macOS)
import CoreGraphics

/// Rasterizes top-down drawing in points into a native macOS image or caller-supplied context.
public enum MacBitmapRenderer {
    /// Rasterizes drawing into an sRGB image at the given number of pixels per point.
    public static func image(
        size: CGSize,
        scale: Double,
        opaque: Bool,
        draw: (CoreGraphics.CGContext) -> Void
    ) -> CoreGraphics.CGImage? {
        guard scale.isFinite, scale > 0,
              let width = Int(exactly: (size.width * scale).rounded()), width > 0,
              let height = Int(exactly: (size.height * scale).rounded()), height > 0,
              let colorSpace = CoreGraphics.CGColorSpace(name: CoreGraphics.CGColorSpace.sRGB),
              let context = CoreGraphics.CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: (opaque ? CoreGraphics.CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue
              )
        else { return nil }

        context.scaleBy(x: scale, y: scale)
        Self.draw(in: context, size: size, opaque: opaque, draw)
        return context.makeImage()
    }

    /// Draws in top-down point coordinates and restores the caller's graphics state.
    public static func draw(
        in context: CoreGraphics.CGContext,
        size: CGSize,
        opaque: Bool,
        _ draw: (CoreGraphics.CGContext) -> Void
    ) {
        context.saveGState()
        defer { context.restoreGState() }

        if opaque {
            context.setFillColor(CoreGraphics.CGColor(gray: 1, alpha: 1))
            context.fill(CoreGraphics.CGRect(x: 0, y: 0, width: size.width, height: size.height))
        }

        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        draw(context)
    }
}
#endif
