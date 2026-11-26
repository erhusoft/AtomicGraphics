import Testing
import WinCoreGraphics

@Suite("StrokeGradientRaster")
struct StrokeGradientRasterTests {
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)

    /// A gradient stroke paints the band around its outline, not the interior: a square's border is painted and its
    /// centre is left alone.
    @Test func aGradientStrokePaintsOnlyTheBand() {
        let target = SoftwarePixelBufferRenderTarget(width: 9, height: 9)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        let square: [[CGPoint]] = [[
            CGPoint(x: 1, y: 1), CGPoint(x: 8, y: 1), CGPoint(x: 8, y: 8), CGPoint(x: 1, y: 8), CGPoint(x: 1, y: 1),
        ]]
        target.execute(commands: [
            .strokeLinearGradient(
                square, lineWidth: 2,
                start: CGPoint(x: 0, y: 0), end: CGPoint(x: 9, y: 0),
                stops: [CGGradientStop(color: red, location: 0), CGGradientStop(color: blue, location: 1)],
                alpha: 1
            ),
        ])
        _ = target.endDraw()

        // The left edge of the square (x = 1) is red-ish, the right edge (x = 8) blue-ish, the centre untouched.
        let left = target.pixels[4 * 9 + 1]
        let right = target.pixels[4 * 9 + 8]
        let centre = target.pixels[4 * 9 + 4]
        #expect((left >> 16) & 0xFF > 200)
        #expect(right & 0xFF > 200)
        #expect(centre >> 24 == 0)
    }
}
