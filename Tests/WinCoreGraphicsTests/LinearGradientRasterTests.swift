import Testing
import WinCoreGraphics

@Suite("LinearGradientRaster")
struct LinearGradientRasterTests {
    /// A horizontal gradient from red to blue: the first pixel is red and the last one is blue.
    @Test func aHorizontalGradientRunsFromItsFirstStopToItsLast() {
        let target = SoftwarePixelBufferRenderTarget(width: 10, height: 1)
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)

        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .fillLinearGradient(
                CGRect(x: 0, y: 0, width: 10, height: 1),
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 10, y: 0),
                stops: [CGGradientStop(color: red, location: 0), CGGradientStop(color: blue, location: 1)],
                alpha: 1
            )
        ])
        _ = target.endDraw()

        let first = target.pixels[0]
        let last = target.pixels[9]
        #expect((first >> 16) & 0xFF > 200)
        #expect(first & 0xFF < 50)
        #expect(last & 0xFF > 200)
        #expect((last >> 16) & 0xFF < 50)
    }
}
