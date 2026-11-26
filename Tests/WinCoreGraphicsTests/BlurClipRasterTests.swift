import Testing
import WinCoreGraphics

@Suite("BlurClipRaster")
struct BlurClipRasterTests {
    /// A blurred layer is composited only inside the clip that is active when the layer ends.
    @Test func aBlurredLayerDoesNotSpreadOutsideTheClip() {
        let target = SoftwarePixelBufferRenderTarget(width: 10, height: 1)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .pushClip(CGRect(x: 0, y: 0, width: 5, height: 1)),
            .beginBlur(radius: 1),
            .fillRect(CGRect(x: 4, y: 0, width: 1, height: 1), CGColor(red: 1, green: 0, blue: 0, alpha: 1), 1),
            .endBlur,
            .popClip,
        ])
        _ = target.endDraw()

        // The blur reaches two pixels past the dot at x = 4; x = 5 and x = 6 lie outside the clip (x < 5).
        #expect(target.pixels[3] >> 24 > 0)
        #expect(target.pixels[5] >> 24 == 0)
        #expect(target.pixels[6] >> 24 == 0)
    }
}
