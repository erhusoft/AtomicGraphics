import Testing
import WinCoreGraphics

@Suite("StrokeAngularEllipticalRaster")
struct StrokeAngularEllipticalRasterTests {
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)
    private let square: [[CGPoint]] = [[
        CGPoint(x: 1, y: 1), CGPoint(x: 8, y: 1), CGPoint(x: 8, y: 8), CGPoint(x: 1, y: 8), CGPoint(x: 1, y: 1),
    ]]

    /// An angular gradient stroke paints the band only, with the colour at each border pixel's angle.
    @Test func anAngularGradientStrokePaintsOnlyTheBand() {
        let target = SoftwarePixelBufferRenderTarget(width: 9, height: 9)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .strokeAngularGradient(
                square, lineWidth: 2, center: CGPoint(x: 4.5, y: 4.5), startAngle: 0, endAngle: 2 * Double.pi,
                stops: [CGGradientStop(color: red, location: 0), CGGradientStop(color: blue, location: 1)], alpha: 1
            ),
        ])
        _ = target.endDraw()

        #expect((target.pixels[4 * 9 + 8] >> 16) & 0xFF > 200)
        #expect(target.pixels[4 * 9 + 4] >> 24 == 0)
    }

    /// An elliptical gradient stroke paints the band; the stroke's colour depends on the fraction of the rect.
    @Test func anEllipticalGradientStrokePaintsOnlyTheBand() {
        let target = SoftwarePixelBufferRenderTarget(width: 9, height: 9)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [
            .strokeEllipticalGradient(
                square, lineWidth: 2, rect: CGRect(x: 0, y: 0, width: 9, height: 9),
                center: CGPoint(x: 4.5, y: 4.5), startFraction: 0, endFraction: 0.5,
                stops: [CGGradientStop(color: red, location: 0), CGGradientStop(color: blue, location: 1)], alpha: 1
            ),
        ])
        _ = target.endDraw()

        #expect(target.pixels[4 * 9 + 1] >> 24 > 0)
        #expect(target.pixels[4 * 9 + 4] >> 24 == 0)
    }
}
