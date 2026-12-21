#if os(macOS)
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import AtomicGraphics

struct MacImageDecoderTests {
    @Test(arguments: [1, 6])
    func decodesTheThumbnailAtItsOrientedPixelSize(orientation: Int) throws {
        let image = try #require(MacBitmapRenderer.image(size: .init(width: 24, height: 12), scale: 1, opaque: true) { _ in })
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))

        let decoded = try #require(MacImageDecoder.decode(data as Data))
        let expectedWidth = orientation == 1 ? 24 : 12
        let expectedHeight = orientation == 1 ? 12 : 24
        #expect(decoded.pixelWidth == expectedWidth)
        #expect(decoded.pixelHeight == expectedHeight)
        #expect(decoded.image.width == expectedWidth)
        #expect(decoded.image.height == expectedHeight)
    }

    @Test func rejectsInvalidImageBytes() {
        #expect(MacImageDecoder.decode(Data([0, 1, 2, 3])) == nil)
    }
}
#endif
