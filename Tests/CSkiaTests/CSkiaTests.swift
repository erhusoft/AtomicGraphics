import Testing
import CSkia

/// Skia draws on the GPU, off the screen, what it is asked to, when it is built in.
@Suite struct CSkiaTests {
    @Test(.enabled(if: skb_available() == 1, "Skia is not built: Scripts/build-skia.sh"))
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

    @Test(.enabled(if: skb_available() == 1, "Skia is not built: Scripts/build-skia.sh"))
    func aLineOfTextThatDoesNotFitIsLeftToTheCaller() throws {
        let context = try #require(skb_create(40, 20, 0))
        defer { skb_destroy(context) }
        skb_begin(context, 1, 1, 1, 1, 1)
        let words = "A line far too long for the box"
        #expect(skb_text(context, words, words.utf8.count, nil, 0, 12, 0, 0, 0, 0, 40, 20, 0, 0, 0, 0, 1) == 0)
        #expect(skb_text(context, "Hi", 2, nil, 0, 12, 0, 0, 0, 0, 40, 20, 0, 0, 0, 0, 1) == 1)
    }
}
