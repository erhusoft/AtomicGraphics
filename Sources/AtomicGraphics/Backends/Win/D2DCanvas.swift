#if os(Windows)
// The canvas that takes the place of a CGContext on Windows (see `CDirect2DCanvas.h`).
@_exported import CDirect2DCanvas

/// A picture already decoded, which can be drawn in any canvas.
public final class D2DImage: @unchecked Sendable {
    public let native: OpaquePointer
    public let width: Int
    public let height: Int

    private init?(_ native: OpaquePointer?) {
        guard let native else { return nil }
        self.native = native
        var width: UInt32 = 0, height: UInt32 = 0
        D2DCanvasImageGetSize(native, &width, &height)
        (self.width, self.height) = (Int(width), Int(height))
    }

    /// The picture of a file of any kind that Windows reads.
    public convenience init?(encoded bytes: some Collection<UInt8>) {
        let bytes = Array(bytes)
        self.init(bytes.withUnsafeBufferPointer { $0.baseAddress.flatMap { D2DCanvasImageDecode($0, bytes.count) } })
    }

    /// A picture of pixels: red, green, blue and alpha of each, not premultiplied.
    public convenience init?(pixels: [UInt8], width: Int, height: Int) {
        guard width > 0, height > 0, pixels.count >= width * height * 4 else { return nil }
        self.init(pixels.withUnsafeBufferPointer { D2DCanvasImageCreate($0.baseAddress!, UInt32(width), UInt32(height)) })
    }

    deinit { D2DCanvasImageRelease(native) }
}
#endif
