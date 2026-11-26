import Testing
import WinCoreGraphics

@Suite("RadialRaster")
struct RadialRasterTests {
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)

    /// The centre takes the first stop and the far corner, beyond the end radius, takes the last stop.
    @Test func aRadialGradientRunsFromItsCentreOutward() {
        let target = SoftwarePixelBufferRenderTarget(width: 9, height: 9)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .fillRadialGradient(
                CGRect(x: 0, y: 0, width: 9, height: 9),
                center: CGPoint(x: 4.5, y: 4.5),
                startRadius: 0,
                endRadius: 4.5,
                stops: [CGGradientStop(color: red, location: 0), CGGradientStop(color: blue, location: 1)],
                alpha: 1
            ),
        ])
        _ = target.endDraw()

        let centre = target.pixels[4 * 9 + 4]
        let corner = target.pixels[0]
        #expect((centre >> 16) & 0xFF > 230)
        #expect(centre & 0xFF < 25)
        #expect(corner & 0xFF > 230)
        #expect((corner >> 16) & 0xFF < 25)
    }
}
