import Testing
import WinCoreGraphics

@Suite("StrokeRadialGradientRaster")
struct StrokeRadialGradientRasterTests {
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)

    /// A radial gradient stroke paints the band around its outline only; the interior stays unpainted.
    @Test func aRadialGradientStrokePaintsOnlyTheBand() {
        let target = SoftwarePixelBufferRenderTarget(width: 9, height: 9)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        let square: [[CGPoint]] = [[
            CGPoint(x: 1, y: 1), CGPoint(x: 8, y: 1), CGPoint(x: 8, y: 8), CGPoint(x: 1, y: 8), CGPoint(x: 1, y: 1),
        ]]
        target.execute(commands: [
            .strokeRadialGradient(
                square, lineWidth: 2,
                center: CGPoint(x: 4.5, y: 4.5), startRadius: 0, endRadius: 6,
                stops: [CGGradientStop(color: red, location: 0), CGGradientStop(color: blue, location: 1)],
                alpha: 1
            ),
        ])
        _ = target.endDraw()

        #expect(target.pixels[4 * 9 + 1] >> 24 > 0)
        #expect(target.pixels[4 * 9 + 8] >> 24 > 0)
        #expect(target.pixels[4 * 9 + 4] >> 24 == 0)
    }
}
