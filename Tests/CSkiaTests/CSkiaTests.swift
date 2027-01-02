import Testing
import CSkia
import AtomicGraphics

/// Skia draws on the GPU, off the screen, what it is asked to, when it is built in.
@Suite struct CSkiaTests {
    @Test(.enabled(if: skb_available() == 1, "Skia is not built: Scripts/build-skia.sh / Scripts/build-skia-win.ps1"))
    func aFilledRectangleIsDrawnWhereItIs() throws {
        let context = try #require(skb_create(20, 10, 0))
        defer { skb_destroy(context) }
        skb_begin(context, 1, 0, 0, 0, 0)
        skb_path_reset(context)
        skb_path_move(context, 10, 0)
        skb_path_line(context, 20, 0)
        skb_path_line(context, 20, 10)
        skb_path_line(context, 10, 10)
        skb_path_close(context)
        skb_fill(context, 0, 1, 0, 0, 1)
        skb_finish(context, 1)
        var pixels = [UInt8](repeating: 0, count: 20 * 10 * 4)
        #expect(skb_read(context, &pixels, 20 * 4) == 1)
        func pixel(_ x: Int, _ y: Int) -> [UInt8] { Array(pixels[(y * 20 + x) * 4..<(y * 20 + x) * 4 + 4]) }
        #expect(pixel(15, 5) == [255, 0, 0, 255])
        #expect(pixel(4, 5) == [0, 0, 0, 0])
    }

    @Test(.enabled(if: skb_available() == 1, "Skia is not built: Scripts/build-skia.sh / Scripts/build-skia-win.ps1"))
    func aLineOfTextThatDoesNotFitIsLeftToTheCaller() throws {
        let context = try #require(skb_create(40, 20, 0))
        defer { skb_destroy(context) }
        skb_begin(context, 1, 1, 1, 1, 1)
        let words = "A line far too long for the box"
        #expect(skb_text(context, words, words.utf8.count, nil, 0, 12, 0, 0, 0, 0, 40, 20, 0, 0, 0, 0, 1) == 0)
        #expect(skb_text(context, "Hi", 2, nil, 0, 12, 0, 0, 0, 0, 40, 20, 0, 0, 0, 0, 1) == 1)
    }

    #if os(Windows)
    @Test(.enabled(if: skb_available() == 1, "Skia D3D12 is not built (ATOMIC_SKIA_PATH)"))
    func d3d12ShapesAndTextMatchDirect2D() throws {
        let w = 128, h = 96

        // 1. Render shapes with Skia D3D12 offscreen.
        let sk = try #require(skb_create(Int32(w), Int32(h), 0))
        defer { skb_destroy(sk) }
        skb_begin(sk, 1, 1, 1, 1, 1)
        // Red filled rectangle [8..48, 8..40]
        skb_rect(sk, 8, 8, 40, 32, 1, 0, 0, 1)
        // Blue filled oval [64..116, 8..52]
        skb_oval(sk, 64, 8, 52, 44, 0, 0, 1, 1)
        // Green filled triangle path
        skb_path_reset(sk)
        skb_path_move(sk, 12, 86)
        skb_path_line(sk, 52, 52)
        skb_path_line(sk, 92, 86)
        skb_path_close(sk)
        skb_fill(sk, 0, 0, 0.75, 0, 1)
        skb_finish(sk, 1)

        var skRGBA = [UInt8](repeating: 0, count: w * h * 4)
        #expect(skb_read(sk, &skRGBA, w * 4) == 1)

        // 2. Render the exact same shapes with Direct2D (WIC offscreen).
        let d2d = try #require(D2DNativeRenderTarget(offscreenSize: CGSize(width: Double(w), height: Double(h))))
        let ctx = CGContext(bounds: CGRect(x: 0, y: 0, width: Double(w), height: Double(h)), renderTarget: d2d)
        d2d.beginDraw()
        d2d.clear(color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 8, y: 8, width: 40, height: 32))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 64, y: 8, width: 52, height: 44))
        let tri = CGPath()
        tri.move(to: CGPoint(x: 12, y: 86))
        tri.addLine(to: CGPoint(x: 52, y: 52))
        tri.addLine(to: CGPoint(x: 92, y: 86))
        tri.closeSubpath()
        ctx.setFillColor(CGColor(red: 0, green: 0.75, blue: 0, alpha: 1))
        ctx.fillPath(tri)
        ctx.flush()
        #expect(d2d.endDraw() == true)
        let d2dBGRA = try #require(d2d.readOffscreenBGRA())

        // Compare Skia RGBA against Direct2D BGRA pixel by pixel.
        var totalDiff = 0.0
        var farPixels = 0
        var nonWhiteSkia = 0
        for i in 0..<(w * h) {
            let sr = Int(skRGBA[i * 4 + 0])
            let sg = Int(skRGBA[i * 4 + 1])
            let sb = Int(skRGBA[i * 4 + 2])
            let dr = Int(d2dBGRA[i * 4 + 2])
            let dg = Int(d2dBGRA[i * 4 + 1])
            let db = Int(d2dBGRA[i * 4 + 0])
            if sr < 250 || sg < 250 || sb < 250 { nonWhiteSkia += 1 }
            let diff = max(abs(sr - dr), max(abs(sg - dg), abs(sb - db)))
            totalDiff += Double(abs(sr - dr) + abs(sg - dg) + abs(sb - db)) / 3.0
            if diff > 16 { farPixels += 1 }
        }
        let meanDiff = totalDiff / Double(w * h)
        let farPct = Double(farPixels) * 100.0 / Double(w * h)
        #expect(nonWhiteSkia > 2000)
        #expect(meanDiff < 2.0)
        #expect(farPct < 1.0)

        // 3. Render DirectWrite text on Skia D3D12 and verify visible antialiased ink inside bounds.
        skb_begin(sk, 1, 1, 1, 1, 1)
        let sampleText = "Hello Skia"
        #expect(skb_text(sk, sampleText, sampleText.utf8.count, "Segoe UI", 0, 18, 0, 0, 8, 12, 112, 40, 0, 0, 0, 0, 1) == 1)
        skb_finish(sk, 1)
        var textRGBA = [UInt8](repeating: 0, count: w * h * 4)
        #expect(skb_read(sk, &textRGBA, w * 4) == 1)

        var darkTextPixels = 0
        var grayTextPixels = 0
        for i in 0..<(w * h) {
            let r = textRGBA[i * 4]
            if r < 64 { darkTextPixels += 1 }
            else if r < 245 { grayTextPixels += 1 }
        }
        #expect(darkTextPixels > 80)
        #expect(grayTextPixels > 40)
    }
    #endif
}
