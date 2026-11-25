import Testing
import WinCoreGraphics

@Suite("BlurRaster")
struct BlurRasterTests {
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)

    /// A blurred dot spreads into its neighbours and leaves the far corner empty.
    @Test func aBlurredDotSpreadsIntoItsNeighbours() {
        let target = SoftwarePixelBufferRenderTarget(width: 9, height: 9)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .beginBlur(radius: 1),
            .fillRect(CGRect(x: 4, y: 4, width: 1, height: 1), red, 1),
            .endBlur,
        ])
        _ = target.endDraw()

        let centre = target.pixels[4 * 9 + 4] >> 24
        let neighbour = target.pixels[4 * 9 + 5] >> 24
        let corner = target.pixels[0] >> 24
        #expect(centre < 255)
        #expect(neighbour > 0)
        #expect(corner == 0)
    }

    /// A zero radius leaves the content as it was drawn.
    @Test func aZeroRadiusBlurKeepsTheContent() {
        let target = SoftwarePixelBufferRenderTarget(width: 9, height: 9)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .beginBlur(radius: 0),
            .fillRect(CGRect(x: 4, y: 4, width: 1, height: 1), red, 1),
            .endBlur,
        ])
        _ = target.endDraw()

        #expect(target.pixels[4 * 9 + 4] == 0xFFFF0000)
        #expect(target.pixels[4 * 9 + 5] == 0)
    }

    /// Drawing after `endBlur` is not blurred.
    @Test func drawingAfterEndBlurIsSharp() {
        let target = SoftwarePixelBufferRenderTarget(width: 9, height: 9)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .beginBlur(radius: 2),
            .endBlur,
            .fillRect(CGRect(x: 0, y: 0, width: 1, height: 1), red, 1),
        ])
        _ = target.endDraw()

        #expect(target.pixels[0] == 0xFFFF0000)
    }
}
