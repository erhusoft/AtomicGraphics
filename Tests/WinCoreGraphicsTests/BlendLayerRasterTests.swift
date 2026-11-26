import Testing
import WinCoreGraphics

@Suite("BlendLayerRaster")
struct BlendLayerRasterTests {
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let green = CGColor(red: 0, green: 1, blue: 0, alpha: 1)

    /// Multiply combines the layer with what is beneath it: red over green is black.
    @Test func multiplyOfRedOverGreenIsBlack() {
        let target = SoftwarePixelBufferRenderTarget(width: 1, height: 1)
        target.beginDraw()
        target.clear(color: green)
        target.execute(commands: [
            .beginBlendLayer(.multiply),
            .fillRect(CGRect(x: 0, y: 0, width: 1, height: 1), red, 1),
            .endBlendLayer,
        ])
        _ = target.endDraw()

        #expect(target.pixels[0] & 0x00FFFFFF == 0)
        #expect(target.pixels[0] >> 24 == 255)
    }

    /// Normal is ordinary source-over: red over green is red.
    @Test func normalIsSourceOver() {
        let target = SoftwarePixelBufferRenderTarget(width: 1, height: 1)
        target.beginDraw()
        target.clear(color: green)
        target.execute(commands: [
            .beginBlendLayer(.normal),
            .fillRect(CGRect(x: 0, y: 0, width: 1, height: 1), red, 1),
            .endBlendLayer,
        ])
        _ = target.endDraw()

        #expect(target.pixels[0] == 0xFFFF0000)
    }

    /// Source-atop keeps only the layer where the backdrop is opaque; over a transparent backdrop nothing is drawn.
    @Test func sourceAtopOverATransparentBackdropDrawsNothing() {
        let target = SoftwarePixelBufferRenderTarget(width: 1, height: 1)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .beginBlendLayer(.sourceAtop),
            .fillRect(CGRect(x: 0, y: 0, width: 1, height: 1), red, 1),
            .endBlendLayer,
        ])
        _ = target.endDraw()

        #expect(target.pixels[0] >> 24 == 0)
    }
}
