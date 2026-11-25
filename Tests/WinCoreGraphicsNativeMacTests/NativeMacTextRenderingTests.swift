#if canImport(AppKit)
import Testing
import WinCoreGraphics

/// Native text rendering check for macOS only: it depends on the AppKit system font. It is kept out of the headless
/// suite (`WinCoreGraphicsTests`), which does not depend on any native framework.
@Suite("WinCoreGraphicsNativeMac")
struct WinCoreGraphicsNativeMacTests {
    @Test
    func testNativeTextRenderingUsesDistinctGlyphs() {
        func render(_ text: String) -> [UInt32] {
            let target = SoftwarePixelBufferRenderTarget(width: 48, height: 32)
            target.beginDraw()
            target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
            target.execute(commands: [
                .drawText(
                    text,
                    CGRect(x: 2, y: 2, width: 44, height: 28),
                    "System",
                    16,
                    CGColor(red: 0, green: 0, blue: 0, alpha: 1)
                )
            ])
            _ = target.endDraw()
            return target.pixels
        }

        #expect(render("a") != render("d"))
    }
}
#endif
