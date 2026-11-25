import Testing
import WinCoreGraphics

@Suite("PolygonClipRaster")
struct PolygonClipRasterTests {
    /// Drawing inside a polygon clip paints the inside of the polygon and leaves the outside untouched.
    @Test func aTriangleClipPaintsInsideAndNotOutside() {
        let target = SoftwarePixelBufferRenderTarget(width: 10, height: 10)
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        let triangle = [
            CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 0, y: 10), CGPoint(x: 0, y: 0),
        ]

        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .pushClipPolygons([triangle]),
            .fillRect(CGRect(x: 0, y: 0, width: 10, height: 10), red, 1),
            .popClip,
        ])
        _ = target.endDraw()

        #expect(target.pixels[1 * 10 + 1] == 0xFFFF0000)
        #expect(target.pixels[9 * 10 + 9] == 0)
    }
}
