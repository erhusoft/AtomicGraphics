import Testing
import WinCoreGraphics

@Suite("AngularEllipticalRaster")
struct AngularEllipticalRasterTests {
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)

    /// An angular gradient starts at `startAngle` on the positive x axis and turns clockwise: the pixel to the right of
    /// the centre is the first stop, and the pixel to the left (half a turn on) is part way to the last.
    @Test func anAngularGradientTurnsAroundItsCentre() {
        let target = SoftwarePixelBufferRenderTarget(width: 9, height: 9)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .fillAngularGradient(
                CGRect(x: 0, y: 0, width: 9, height: 9),
                center: CGPoint(x: 4.5, y: 4.5), startAngle: 0, endAngle: 2 * Double.pi,
                stops: [CGGradientStop(color: red, location: 0), CGGradientStop(color: blue, location: 1)],
                alpha: 1
            ),
        ])
        _ = target.endDraw()

        let right = target.pixels[4 * 9 + 8]
        let left = target.pixels[4 * 9 + 0]
        #expect((right >> 16) & 0xFF > 230)
        #expect((left >> 16) & 0xFF < 200)
        #expect(left & 0xFF > 60)
    }

    /// An elliptical gradient fills from its centre; a corner, beyond the end radius, takes the last stop.
    @Test func anEllipticalGradientRunsFromItsCentreOutward() {
        let target = SoftwarePixelBufferRenderTarget(width: 9, height: 9)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .fillEllipticalGradient(
                CGRect(x: 0, y: 0, width: 9, height: 9),
                center: CGPoint(x: 4.5, y: 4.5), startFraction: 0, endFraction: 0.5,
                stops: [CGGradientStop(color: red, location: 0), CGGradientStop(color: blue, location: 1)],
                alpha: 1
            ),
        ])
        _ = target.endDraw()

        #expect((target.pixels[4 * 9 + 4] >> 16) & 0xFF > 230)
        #expect(target.pixels[0] & 0xFF > 230)
    }
}
