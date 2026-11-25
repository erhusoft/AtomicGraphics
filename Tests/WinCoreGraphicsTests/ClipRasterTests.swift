import Testing
import WinCoreGraphics

@Suite("ClipRaster")
struct ClipRasterTests {
    /// Drawing inside a clip paints only the part of the rectangle that lies in the clip.
    @Test func aFillOutsideTheClipLeavesThePixelsUntouched() {
        let target = SoftwarePixelBufferRenderTarget(width: 10, height: 1)
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)

        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .pushClip(CGRect(x: 0, y: 0, width: 5, height: 1)),
            .fillRect(CGRect(x: 0, y: 0, width: 10, height: 1), red, 1),
            .popClip,
        ])
        _ = target.endDraw()

        #expect(target.pixels[2] == 0xFFFF0000)
        #expect(target.pixels[7] == 0)
    }

    /// After `popClip`, drawing is no longer limited.
    @Test func aFillAfterPopClipIsNotLimited() {
        let target = SoftwarePixelBufferRenderTarget(width: 10, height: 1)
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)

        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .pushClip(CGRect(x: 0, y: 0, width: 5, height: 1)),
            .popClip,
            .fillRect(CGRect(x: 0, y: 0, width: 10, height: 1), red, 1),
        ])
        _ = target.endDraw()

        #expect(target.pixels[7] == 0xFFFF0000)
    }
}
