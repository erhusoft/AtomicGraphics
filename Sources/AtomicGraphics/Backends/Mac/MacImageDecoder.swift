#if os(macOS)
import Foundation
import ImageIO

/// Decodes encoded image data into native macOS images.
public enum MacImageDecoder {
    public final class DecodedImage {
        public let image: CGImage
        /// The dimensions in pixels after accounting for the source orientation.
        public let pixelWidth: Int
        public let pixelHeight: Int

        fileprivate init(image: CGImage, pixelWidth: Int, pixelHeight: Int) {
            self.image = image
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
        }
    }

    /// Creates an orientation-correct thumbnail of the first image at its original pixel size.
    public static func decode(_ data: Data) -> DecodedImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(width, height),
              ] as CFDictionary)
        else { return nil }

        // EXIF orientations 5 through 8 exchange the width and height.
        let isSideways = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return DecodedImage(image: image, pixelWidth: isSideways ? height : width,
                            pixelHeight: isSideways ? width : height)
    }
}
#endif
