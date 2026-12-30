import Testing
import AtomicGraphics

/// What a group of opacity draws is what the same drawing draws without the group: the backdrop does not change what
/// a layer keeps, whatever its pixels already carry.
@Suite("OpacityGroupRaster")
struct OpacityGroupRasterTests {
    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let halfRed = CGColor(red: 1, green: 0, blue: 0, alpha: 0.5)
    private let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)

    /// A translucent color inside a group of its own keeps the color it carries: the transparent backdrop it lands
    /// on stays out of its channels. Half red over nothing is red at half coverage, as without the group.
    @Test func aTranslucentColorInsideAGroupKeepsItsColor() {
        let target = SoftwarePixelBufferRenderTarget(width: 1, height: 1)
        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.pushOpacity(1.0)
        target.execute(commands: [.fillRect(CGRect(x: 0, y: 0, width: 1, height: 1), halfRed, 1)])
        target.popOpacity()
        _ = target.endDraw()

        #expect(target.pixels[0] == (127 << 24) | 0x00FF0000)
    }

    /// The same drawing inside a full group lands on the same pixels as without it, to the last bit of rounding.
    @Test func aFullGroupLeavesTheDrawingAsItIs() {
        func drawn(inGroup: Bool) -> [UInt32] {
            let target = SoftwarePixelBufferRenderTarget(width: 2, height: 1)
            target.beginDraw()
            target.clear(color: white)
            if inGroup { target.pushOpacity(1.0) }
            target.execute(commands: [
                .fillRect(CGRect(x: 0, y: 0, width: 1, height: 1), halfRed, 1),
                .fillEllipse(CGRect(x: 1, y: 0, width: 2, height: 1), red, 1),
            ])
            if inGroup { target.popOpacity() }
            _ = target.endDraw()
            return target.pixels
        }

        let without = drawn(inGroup: false)
        let within = drawn(inGroup: true)
        for (index, pixel) in within.enumerated() {
            let isSame = zip([
                Int((pixel >> 24) & 0xFF), Int((pixel >> 16) & 0xFF),
                Int((pixel >> 8) & 0xFF), Int(pixel & 0xFF),
            ], [
                Int((without[index] >> 24) & 0xFF), Int((without[index] >> 16) & 0xFF),
                Int((without[index] >> 8) & 0xFF), Int(without[index] & 0xFF),
            ]).allSatisfy { abs($0 - $1) <= 1 }
            #expect(isSame, "pixel \(index): \(pixel) is not \(without[index])")
        }
    }

    /// Half red under a group at half over white, by hand: the layer keeps red at 0.5, the group takes it to 0.25,
    /// and over white each channel is sc·0.25 + white·0.75 — red stays 255, green and blue go to 191.
    @Test func aHalfGroupOverWhiteHalvesTheCoverage() {
        let target = SoftwarePixelBufferRenderTarget(width: 1, height: 1)
        target.beginDraw()
        target.clear(color: white)
        target.pushOpacity(0.5)
        target.execute(commands: [.fillRect(CGRect(x: 0, y: 0, width: 1, height: 1), halfRed, 1)])
        target.popOpacity()
        _ = target.endDraw()

        let value = target.pixels[0]
        #expect(value >> 16 & 0xFF >= 253, "red \(value >> 16 & 0xFF) is not full")
        #expect(abs(Int(value >> 8 & 0xFF) - 191) <= 1, "green \(value >> 8 & 0xFF) is not 191")
        #expect(abs(Int(value & 0xFF) - 191) <= 1, "blue \(value & 0xFF) is not 191")
    }
}
