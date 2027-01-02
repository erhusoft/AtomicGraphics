#if canImport(CoreGraphics) && canImport(AppKit)
import Testing
import Foundation
import CoreGraphics
import AtomicGraphics

/// Reference parity tests comparing `AtomicGraphics.CGContext` directly against real macOS `CoreGraphics.CGContext`.
@Suite("CGContextParity")
struct CGContextParityTests {

    private func makeNativeContext(width: Int = 64, height: Int = 64) -> (CoreGraphics.CGContext, UnsafeMutableRawPointer) {
        let bytesPerRow = width * 4
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bytesPerRow * height, alignment: 16)
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: bytesPerRow * height)
        let colorSpace = CoreGraphics.CGColorSpace(name: CoreGraphics.CGColorSpace.sRGB)!
        let info = CoreGraphics.CGImageAlphaInfo.premultipliedFirst.rawValue | CoreGraphics.CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = CoreGraphics.CGContext(
            data: buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: info
        )!
        return (ctx, buffer)
    }

    private func expectSameTransform(
        _ actual: AtomicGraphics.CGAffineTransform,
        _ expected: CoreGraphics.CGAffineTransform,
        epsilon: Double = 1e-9
    ) {
        #expect(abs(actual.a - Double(expected.a)) < epsilon)
        #expect(abs(actual.b - Double(expected.b)) < epsilon)
        #expect(abs(actual.c - Double(expected.c)) < epsilon)
        #expect(abs(actual.d - Double(expected.d)) < epsilon)
        #expect(abs(actual.tx - Double(expected.tx)) < epsilon)
        #expect(abs(actual.ty - Double(expected.ty)) < epsilon)
    }

    @Test func ctmMatchesCoreGraphicsAcrossTransformSequences() {
        let (native, buffer) = makeNativeContext()
        defer { buffer.deallocate() }
        let ours = AtomicGraphics.CGContext(bounds: AtomicGraphics.CGRect(x: 0, y: 0, width: 64, height: 64))

        expectSameTransform(ours.ctm, native.ctm)

        // Translate then scale: translation must not be scaled.
        native.translateBy(x: 10, y: 20)
        ours.translateBy(x: 10, y: 20)
        expectSameTransform(ours.ctm, native.ctm)

        native.scaleBy(x: 2, y: 3)
        ours.scaleBy(x: 2, y: 3)
        expectSameTransform(ours.ctm, native.ctm)

        // Rotate after translate + scale.
        native.rotate(by: .pi / 6)
        ours.rotate(by: .pi / 6)
        expectSameTransform(ours.ctm, native.ctm)

        // Arbitrary concatenate with shear and translation.
        native.concatenate(CoreGraphics.CGAffineTransform(a: 1.5, b: 0.25, c: -0.5, d: 0.75, tx: 7, ty: -11))
        ours.concatenate(AtomicGraphics.CGAffineTransform(a: 1.5, b: 0.25, c: -0.5, d: 0.75, tx: 7, ty: -11))
        expectSameTransform(ours.ctm, native.ctm)

        // Save, mutate, restore.
        native.saveGState()
        ours.saveGState()
        native.scaleBy(x: 1, y: -1)
        ours.scaleBy(x: 1, y: -1)
        native.translateBy(x: -5, y: 12)
        ours.translateBy(x: -5, y: 12)
        expectSameTransform(ours.ctm, native.ctm)

        native.restoreGState()
        ours.restoreGState()
        expectSameTransform(ours.ctm, native.ctm)
    }

    @Test func ctmScaleThenTranslateMatchesCoreGraphics() {
        let (native, buffer) = makeNativeContext()
        defer { buffer.deallocate() }
        let ours = AtomicGraphics.CGContext(bounds: AtomicGraphics.CGRect(x: 0, y: 0, width: 64, height: 64))

        native.scaleBy(x: 2, y: 4)
        ours.scaleBy(x: 2, y: 4)
        native.translateBy(x: 10, y: 5)
        ours.translateBy(x: 10, y: 5)
        expectSameTransform(ours.ctm, native.ctm)
        #expect(abs(ours.ctm.tx - 20) < 1e-9)
        #expect(abs(ours.ctm.ty - 20) < 1e-9)
    }

    private func renderNative(
        width: Int,
        height: Int,
        draw: (CoreGraphics.CGContext) -> Void
    ) -> [UInt8] {
        let (ctx, buffer) = makeNativeContext(width: width, height: height)
        defer { buffer.deallocate() }
        // White background, then flip to top-left origin so drawing commands use the exact same coordinates.
        ctx.setFillColor(CoreGraphics.CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CoreGraphics.CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        draw(ctx)
        let count = width * height * 4
        return Array(UnsafeBufferPointer(start: buffer.assumingMemoryBound(to: UInt8.self), count: count))
    }

    private func renderOurs(
        width: Int,
        height: Int,
        draw: (AtomicGraphics.CGContext) -> Void
    ) -> [UInt8] {
        let target = SoftwarePixelBufferRenderTarget(width: width, height: height)
        let ctx = AtomicGraphics.CGContext(
            bounds: AtomicGraphics.CGRect(x: 0, y: 0, width: Double(width), height: Double(height)),
            renderTarget: target
        )
        target.beginDraw()
        target.clear(color: AtomicGraphics.CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        draw(ctx)
        ctx.flush()
        _ = target.endDraw()
        var bytes: [UInt8] = []
        bytes.reserveCapacity(width * height * 4)
        for pixel in target.pixels {
            bytes.append(UInt8((pixel >> 24) & 0xFF))
            bytes.append(UInt8((pixel >> 16) & 0xFF))
            bytes.append(UInt8((pixel >> 8) & 0xFF))
            bytes.append(UInt8(pixel & 0xFF))
        }
        return bytes
    }

    private func redChannel(_ bytes: [UInt8], width: Int, x: Int, y: Int) -> UInt8 {
        bytes[(y * width + x) * 4 + 1]
    }

    private func greenChannel(_ bytes: [UInt8], width: Int, x: Int, y: Int) -> UInt8 {
        bytes[(y * width + x) * 4 + 2]
    }

    @Test func transformedRectAndRotatedFillMatchCoreGraphics() {
        let w = 64, h = 64
        let native = renderNative(width: w, height: h) { ctx in
            ctx.setFillColor(CoreGraphics.CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            ctx.saveGState()
            ctx.translateBy(x: 10, y: 12)
            ctx.scaleBy(x: 2, y: 2)
            ctx.fill(CoreGraphics.CGRect(x: 2, y: 3, width: 6, height: 5))
            ctx.restoreGState()

            ctx.setFillColor(CoreGraphics.CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
            ctx.translateBy(x: 45, y: 40)
            ctx.rotate(by: .pi / 4)
            ctx.fill(CoreGraphics.CGRect(x: -8, y: -8, width: 16, height: 16))
        }

        let ours = renderOurs(width: w, height: h) { ctx in
            ctx.setFillColor(AtomicGraphics.CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            ctx.saveGState()
            ctx.translateBy(x: 10, y: 12)
            ctx.scaleBy(x: 2, y: 2)
            ctx.fill(AtomicGraphics.CGRect(x: 2, y: 3, width: 6, height: 5))
            ctx.restoreGState()

            ctx.setFillColor(AtomicGraphics.CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            ctx.translateBy(x: 45, y: 40)
            ctx.rotate(by: .pi / 4)
            ctx.fill(AtomicGraphics.CGRect(x: -8, y: -8, width: 16, height: 16))
        }

        // Translated + scaled rect occupies [14, 26] x [18, 28].
        #expect(redChannel(native, width: w, x: 20, y: 23) == 255)
        #expect(greenChannel(native, width: w, x: 20, y: 23) == 0)
        #expect(redChannel(ours, width: w, x: 20, y: 23) == 255)
        #expect(greenChannel(ours, width: w, x: 20, y: 23) == 0)
        // Original untransformed rect location [2..8, 3..8] must remain white.
        #expect(greenChannel(native, width: w, x: 4, y: 5) == 255)
        #expect(greenChannel(ours, width: w, x: 4, y: 5) == 255)

        // Rotated blue diamond centered at (45, 40): center is blue, corner (45+10, 40+10) is white.
        #expect(redChannel(native, width: w, x: 45, y: 40) == 0)
        #expect(redChannel(ours, width: w, x: 45, y: 40) == 0)
        #expect(redChannel(native, width: w, x: 55, y: 50) == 255)
        #expect(redChannel(ours, width: w, x: 55, y: 50) == 255)
    }

    @Test func windingAndEvenOddFillRulesMatchCoreGraphics() {
        let w = 64, h = 64
        // Two concentric squares with identical clockwise orientation.
        let makeNativePath = { () -> CoreGraphics.CGPath in
            let p = CoreGraphics.CGMutablePath()
            p.move(to: CoreGraphics.CGPoint(x: 8, y: 8))
            p.addLine(to: CoreGraphics.CGPoint(x: 56, y: 8))
            p.addLine(to: CoreGraphics.CGPoint(x: 56, y: 56))
            p.addLine(to: CoreGraphics.CGPoint(x: 8, y: 56))
            p.closeSubpath()
            p.move(to: CoreGraphics.CGPoint(x: 20, y: 20))
            p.addLine(to: CoreGraphics.CGPoint(x: 44, y: 20))
            p.addLine(to: CoreGraphics.CGPoint(x: 44, y: 44))
            p.addLine(to: CoreGraphics.CGPoint(x: 20, y: 44))
            p.closeSubpath()
            return p
        }
        let makeOurPath = { () -> AtomicGraphics.CGPath in
            let p = AtomicGraphics.CGPath()
            p.move(to: AtomicGraphics.CGPoint(x: 8, y: 8))
            p.addLine(to: AtomicGraphics.CGPoint(x: 56, y: 8))
            p.addLine(to: AtomicGraphics.CGPoint(x: 56, y: 56))
            p.addLine(to: AtomicGraphics.CGPoint(x: 8, y: 56))
            p.closeSubpath()
            p.move(to: AtomicGraphics.CGPoint(x: 20, y: 20))
            p.addLine(to: AtomicGraphics.CGPoint(x: 44, y: 20))
            p.addLine(to: AtomicGraphics.CGPoint(x: 44, y: 44))
            p.addLine(to: AtomicGraphics.CGPoint(x: 20, y: 44))
            p.closeSubpath()
            return p
        }

        let nativeWinding = renderNative(width: w, height: h) { ctx in
            ctx.setFillColor(CoreGraphics.CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            ctx.addPath(makeNativePath())
            ctx.fillPath(using: .winding)
        }
        let ourWinding = renderOurs(width: w, height: h) { ctx in
            ctx.setFillColor(AtomicGraphics.CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            ctx.fillPath(makeOurPath())
        }
        // Center (32, 32) is filled under winding rule (winding == 2 != 0).
        #expect(greenChannel(nativeWinding, width: w, x: 32, y: 32) == 0)
        #expect(greenChannel(ourWinding, width: w, x: 32, y: 32) == 0)

        let nativeEvenOdd = renderNative(width: w, height: h) { ctx in
            ctx.setFillColor(CoreGraphics.CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            ctx.addPath(makeNativePath())
            ctx.fillPath(using: .evenOdd)
        }
        let ourEvenOdd = renderOurs(width: w, height: h) { ctx in
            ctx.setFillColor(AtomicGraphics.CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            ctx.fillPath(makeOurPath(), using: .evenOdd)
        }
        // Center (32, 32) is a hole under even-odd rule; outer ring (14, 32) is filled.
        #expect(greenChannel(nativeEvenOdd, width: w, x: 32, y: 32) == 255)
        #expect(greenChannel(ourEvenOdd, width: w, x: 32, y: 32) == 255)
        #expect(greenChannel(nativeEvenOdd, width: w, x: 14, y: 32) == 0)
        #expect(greenChannel(ourEvenOdd, width: w, x: 14, y: 32) == 0)
    }

    @Test func quadraticCurveFillMatchesCoreGraphics() {
        let w = 64, h = 64
        // Arch from (8, 54) with control (32, 2) to (56, 54). True apex at t=0.5 is (32, 28).
        let native = renderNative(width: w, height: h) { ctx in
            let p = CoreGraphics.CGMutablePath()
            p.move(to: CoreGraphics.CGPoint(x: 8, y: 54))
            p.addQuadCurve(to: CoreGraphics.CGPoint(x: 56, y: 54), control: CoreGraphics.CGPoint(x: 32, y: 2))
            p.closeSubpath()
            ctx.setFillColor(CoreGraphics.CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            ctx.addPath(p)
            ctx.fillPath()
        }
        let ours = renderOurs(width: w, height: h) { ctx in
            let p = AtomicGraphics.CGPath()
            p.move(to: AtomicGraphics.CGPoint(x: 8, y: 54))
            p.addQuadCurve(to: AtomicGraphics.CGPoint(x: 56, y: 54), control: AtomicGraphics.CGPoint(x: 32, y: 2))
            p.closeSubpath()
            ctx.setFillColor(AtomicGraphics.CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            ctx.fillPath(p)
        }

        // Above apex (32, 22) is white; below apex (32, 34) is red.
        #expect(greenChannel(native, width: w, x: 32, y: 22) == 255)
        #expect(greenChannel(ours, width: w, x: 32, y: 22) == 255)
        #expect(greenChannel(native, width: w, x: 32, y: 34) == 0)
        #expect(greenChannel(ours, width: w, x: 32, y: 34) == 0)
    }

    @Test func textMatrixAndTextPositionMatchCoreGraphicsBehavior() {
        let (native, buffer) = makeNativeContext()
        defer { buffer.deallocate() }
        let ours = AtomicGraphics.CGContext(bounds: AtomicGraphics.CGRect(x: 0, y: 0, width: 64, height: 64))

        // Initial textMatrix is identity and textPosition is (0, 0).
        expectSameTransform(ours.textMatrix, native.textMatrix)
        #expect(abs(ours.textPosition.x - Double(native.textPosition.x)) < 1e-9)
        #expect(abs(ours.textPosition.y - Double(native.textPosition.y)) < 1e-9)

        // Setting textPosition updates tx/ty of textMatrix without changing linear part.
        native.textMatrix = CoreGraphics.CGAffineTransform(scaleX: 1, y: -1)
        ours.textMatrix = AtomicGraphics.CGAffineTransform(scaleX: 1, y: -1)
        native.textPosition = CoreGraphics.CGPoint(x: 15, y: 42)
        ours.textPosition = AtomicGraphics.CGPoint(x: 15, y: 42)
        expectSameTransform(ours.textMatrix, native.textMatrix)

        // saveGState / restoreGState MUST NOT save or restore textMatrix / textPosition!
        native.saveGState()
        ours.saveGState()
        native.textPosition = CoreGraphics.CGPoint(x: 33, y: 12)
        ours.textPosition = AtomicGraphics.CGPoint(x: 33, y: 12)
        native.restoreGState()
        ours.restoreGState()
        expectSameTransform(ours.textMatrix, native.textMatrix)
        #expect(abs(ours.textPosition.x - 33) < 1e-9)
        #expect(abs(ours.textPosition.y - 12) < 1e-9)
    }

    @Test func thinOutlineWithHolesMatchesCoreGraphics() {
        // Reproduces Segoe Fluent Icons U+E8B7 (folder) at 12.22 pt: stroke thickness ~0.764 px,
        // horizontal top/bottom bars at y=[5.654, 6.418] and y=[15.582, 16.346] that fall
        // completely between integer+0.5 pixel centers (5.5, 6.5, 15.5, 16.5).
        let w = 24, h = 22
        let stroke = 0.764
        let outerRect = (x0: 3.0, y0: 5.654, x1: 21.0, y1: 16.346)
        let tabRight = 10.5
        let tabDropY = 7.9
        let holeTop = (x0: outerRect.x0 + stroke, y0: outerRect.y0 + stroke, x1: tabRight - stroke, y1: tabDropY - stroke * 0.5)
        let holeBody = (x0: outerRect.x0 + stroke, y0: tabDropY + stroke * 0.5, x1: outerRect.x1 - stroke, y1: outerRect.y1 - stroke)

        let native = renderNative(width: w, height: h) { ctx in
            let p = CoreGraphics.CGMutablePath()
            // Outer contour (CW in Y-down)
            p.move(to: CoreGraphics.CGPoint(x: outerRect.x0, y: outerRect.y0))
            p.addLine(to: CoreGraphics.CGPoint(x: tabRight, y: outerRect.y0))
            p.addLine(to: CoreGraphics.CGPoint(x: tabRight + 1.5, y: tabDropY))
            p.addLine(to: CoreGraphics.CGPoint(x: outerRect.x1, y: tabDropY))
            p.addLine(to: CoreGraphics.CGPoint(x: outerRect.x1, y: outerRect.y1))
            p.addLine(to: CoreGraphics.CGPoint(x: outerRect.x0, y: outerRect.y1))
            p.closeSubpath()
            // Tab hole (CCW in Y-down, opposite winding)
            p.move(to: CoreGraphics.CGPoint(x: holeTop.x0, y: holeTop.y0))
            p.addLine(to: CoreGraphics.CGPoint(x: holeTop.x0, y: holeTop.y1))
            p.addLine(to: CoreGraphics.CGPoint(x: holeTop.x1, y: holeTop.y1))
            p.addLine(to: CoreGraphics.CGPoint(x: holeTop.x1, y: holeTop.y0))
            p.closeSubpath()
            // Body hole (CCW in Y-down, opposite winding)
            p.move(to: CoreGraphics.CGPoint(x: holeBody.x0, y: holeBody.y0))
            p.addLine(to: CoreGraphics.CGPoint(x: holeBody.x0, y: holeBody.y1))
            p.addLine(to: CoreGraphics.CGPoint(x: holeBody.x1, y: holeBody.y1))
            p.addLine(to: CoreGraphics.CGPoint(x: holeBody.x1, y: holeBody.y0))
            p.closeSubpath()

            ctx.setFillColor(CoreGraphics.CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.addPath(p)
            ctx.fillPath(using: .winding)
        }

        let ours = renderOurs(width: w, height: h) { ctx in
            let p = AtomicGraphics.CGPath()
            p.move(to: AtomicGraphics.CGPoint(x: outerRect.x0, y: outerRect.y0))
            p.addLine(to: AtomicGraphics.CGPoint(x: tabRight, y: outerRect.y0))
            p.addLine(to: AtomicGraphics.CGPoint(x: tabRight + 1.5, y: tabDropY))
            p.addLine(to: AtomicGraphics.CGPoint(x: outerRect.x1, y: tabDropY))
            p.addLine(to: AtomicGraphics.CGPoint(x: outerRect.x1, y: outerRect.y1))
            p.addLine(to: AtomicGraphics.CGPoint(x: outerRect.x0, y: outerRect.y1))
            p.closeSubpath()

            p.move(to: AtomicGraphics.CGPoint(x: holeTop.x0, y: holeTop.y0))
            p.addLine(to: AtomicGraphics.CGPoint(x: holeTop.x0, y: holeTop.y1))
            p.addLine(to: AtomicGraphics.CGPoint(x: holeTop.x1, y: holeTop.y1))
            p.addLine(to: AtomicGraphics.CGPoint(x: holeTop.x1, y: holeTop.y0))
            p.closeSubpath()

            p.move(to: AtomicGraphics.CGPoint(x: holeBody.x0, y: holeBody.y0))
            p.addLine(to: AtomicGraphics.CGPoint(x: holeBody.x0, y: holeBody.y1))
            p.addLine(to: AtomicGraphics.CGPoint(x: holeBody.x1, y: holeBody.y1))
            p.addLine(to: AtomicGraphics.CGPoint(x: holeBody.x1, y: holeBody.y0))
            p.closeSubpath()

            ctx.setFillColor(AtomicGraphics.CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fillPath(p, using: .winding)
        }

        // Verify both top bar (y=5..6) and bottom bar (y=15..16) are drawn continuously across x=5..19.
        for x in 5...9 {
            let nativeTopDark = (255 - Int(redChannel(native, width: w, x: x, y: 5)))
                + (255 - Int(redChannel(native, width: w, x: x, y: 6)))
            let ourTopDark = (255 - Int(redChannel(ours, width: w, x: x, y: 5)))
                + (255 - Int(redChannel(ours, width: w, x: x, y: 6)))
            #expect(nativeTopDark > 120)
            #expect(ourTopDark > 120)
        }
        for x in 5...19 {
            let nativeBottomDark = (255 - Int(redChannel(native, width: w, x: x, y: 15)))
                + (255 - Int(redChannel(native, width: w, x: x, y: 16)))
            let ourBottomDark = (255 - Int(redChannel(ours, width: w, x: x, y: 15)))
                + (255 - Int(redChannel(ours, width: w, x: x, y: 16)))
            #expect(nativeBottomDark > 120)
            #expect(ourBottomDark > 120)
        }
        // Body interior hole must stay white in both renderers.
        #expect(redChannel(native, width: w, x: 12, y: 12) == 255)
        #expect(redChannel(ours, width: w, x: 12, y: 12) == 255)

        // Overall pixel parity against CoreGraphics across the entire 24x22 canvas.
        var totalDiff = 0.0
        var maxDiff = 0
        var darkPixels = 0
        for y in 0..<h {
            for x in 0..<w {
                let n = Int(redChannel(native, width: w, x: x, y: y))
                let o = Int(redChannel(ours, width: w, x: x, y: y))
                if n < 250 { darkPixels += 1 }
                let d = abs(n - o)
                totalDiff += Double(d)
                if d > maxDiff { maxDiff = d }
            }
        }
        let meanDiff = totalDiff / Double(w * h)
        #expect(darkPixels > 40)
        #expect(meanDiff < 3.0)
        #expect(maxDiff < 35)
    }

    @Test func antialiasingAndFontSmoothingSemanticsMatchCoreGraphics() {
        let w = 32, h = 32
        func grayAndBlack(_ bytes: [UInt8]) -> (gray: Int, black: Int) {
            var gray = 0, black = 0
            for y in 0..<h {
                for x in 0..<w {
                    let r = redChannel(bytes, width: w, x: x, y: y)
                    if r == 0 { black += 1 }
                    else if r < 255 { gray += 1 }
                }
            }
            return (gray, black)
        }
        func drawNativeTriangle(_ ctx: CoreGraphics.CGContext) {
            ctx.setFillColor(CoreGraphics.CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            ctx.move(to: CoreGraphics.CGPoint(x: 4, y: 4))
            ctx.addLine(to: CoreGraphics.CGPoint(x: 28, y: 12))
            ctx.addLine(to: CoreGraphics.CGPoint(x: 10, y: 28))
            ctx.closePath()
            ctx.fillPath()
        }
        func drawOurTriangle(_ ctx: AtomicGraphics.CGContext) {
            let p = AtomicGraphics.CGPath()
            p.move(to: AtomicGraphics.CGPoint(x: 4, y: 4))
            p.addLine(to: AtomicGraphics.CGPoint(x: 28, y: 12))
            p.addLine(to: AtomicGraphics.CGPoint(x: 10, y: 28))
            p.closeSubpath()
            ctx.setFillColor(AtomicGraphics.CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fillPath(p)
        }

        // 1. Default: antialiased (intermediate gray edge pixels).
        let nDefault = grayAndBlack(renderNative(width: w, height: h) { drawNativeTriangle($0) })
        let oDefault = grayAndBlack(renderOurs(width: w, height: h) { drawOurTriangle($0) })
        #expect(nDefault.gray > 30 && nDefault.black > 100)
        #expect(oDefault.gray > 30 && oDefault.black > 100)

        // 2. shouldAntialias IS saved/restored by saveGState/restoreGState.
        let nShouldRestored = grayAndBlack(renderNative(width: w, height: h) { ctx in
            ctx.saveGState()
            ctx.setShouldAntialias(false)
            ctx.restoreGState()
            drawNativeTriangle(ctx)
        })
        let oShouldRestored = grayAndBlack(renderOurs(width: w, height: h) { ctx in
            ctx.saveGState()
            ctx.setShouldAntialias(false)
            ctx.restoreGState()
            drawOurTriangle(ctx)
        })
        #expect(nShouldRestored.gray > 30)
        #expect(oShouldRestored.gray > 30)

        // 3. allowsAntialiasing is NOT saved/restored by saveGState/restoreGState.
        let nAllowsPersisted = grayAndBlack(renderNative(width: w, height: h) { ctx in
            ctx.saveGState()
            ctx.setAllowsAntialiasing(false)
            ctx.restoreGState()
            drawNativeTriangle(ctx)
        })
        let oAllowsPersisted = grayAndBlack(renderOurs(width: w, height: h) { ctx in
            ctx.saveGState()
            ctx.setAllowsAntialiasing(false)
            ctx.restoreGState()
            drawOurTriangle(ctx)
        })
        #expect(nAllowsPersisted.gray == 0 && nAllowsPersisted.black > 100)
        #expect(oAllowsPersisted.gray == 0 && oAllowsPersisted.black > 100)

        // 4. Effective AA is logical AND: allows=false && should=true -> aliased; allows=true && should=false -> aliased.
        let nAllowsFalse = grayAndBlack(renderNative(width: w, height: h) { ctx in
            ctx.setAllowsAntialiasing(false)
            ctx.setShouldAntialias(true)
            drawNativeTriangle(ctx)
        })
        let oAllowsFalse = grayAndBlack(renderOurs(width: w, height: h) { ctx in
            ctx.setAllowsAntialiasing(false)
            ctx.setShouldAntialias(true)
            drawOurTriangle(ctx)
        })
        #expect(nAllowsFalse.gray == 0 && oAllowsFalse.gray == 0)

        let nShouldFalse = grayAndBlack(renderNative(width: w, height: h) { ctx in
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(false)
            drawNativeTriangle(ctx)
        })
        let oShouldFalse = grayAndBlack(renderOurs(width: w, height: h) { ctx in
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(false)
            drawOurTriangle(ctx)
        })
        #expect(nShouldFalse.gray == 0 && oShouldFalse.gray == 0)
    }

    @Test func drawImageWithInterpolationAlphaAndTransformMatchesCoreGraphics() throws {
        // 2x2 RGBA image:
        // row 0 (top):    (0,0)=RED,  (1,0)=GREEN
        // row 1 (bottom): (0,1)=BLUE, (1,1)=YELLOW
        let imgBytes: [UInt8] = [
            255, 0, 0, 255,    0, 255, 0, 255,
            0, 0, 255, 255,    255, 255, 0, 255,
        ]
        let rawProv = CoreGraphics.CGDataProvider(data: Data(imgBytes) as CFData)
        let prov = try #require(rawProv)
        let rawCS = CoreGraphics.CGColorSpace(name: CoreGraphics.CGColorSpace.sRGB)
        let cs = try #require(rawCS)
        let rawImg = CoreGraphics.CGImage(
            width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
            space: cs, bitmapInfo: CoreGraphics.CGBitmapInfo(rawValue: CoreGraphics.CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
        let img = try #require(rawImg)

        func renderNativeUpright(width: Int, height: Int, draw: (CoreGraphics.CGContext) -> Void) -> [UInt8] {
            let (ctx, buffer) = makeNativeContext(width: width, height: height)
            defer { buffer.deallocate() }
            ctx.setFillColor(CoreGraphics.CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CoreGraphics.CGRect(x: 0, y: 0, width: width, height: height))
            draw(ctx)
            return Array(UnsafeBufferPointer(start: buffer.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
        }

        func rgb(_ bytes: [UInt8], width: Int, x: Int, y: Int) -> (Int, Int, Int) {
            let i = (y * width + x) * 4
            return (Int(bytes[i + 1]), Int(bytes[i + 2]), Int(bytes[i + 3]))
        }

        // 1. Nearest-neighbor upscale 2x2 -> 8x8 with alpha=1: exact 4 quadrants match CoreGraphics.
        let nNearest = renderNativeUpright(width: 8, height: 8) { ctx in
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CoreGraphics.CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let oNearest = renderOurs(width: 8, height: 8) { ctx in
            ctx.interpolationQuality = .none
            ctx.draw(img, in: AtomicGraphics.CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        #expect(rgb(nNearest, width: 8, x: 1, y: 1) == (255, 0, 0))
        #expect(rgb(oNearest, width: 8, x: 1, y: 1) == (255, 0, 0))
        #expect(rgb(nNearest, width: 8, x: 6, y: 1) == (0, 255, 0))
        #expect(rgb(oNearest, width: 8, x: 6, y: 1) == (0, 255, 0))
        #expect(rgb(nNearest, width: 8, x: 1, y: 6) == (0, 0, 255))
        #expect(rgb(oNearest, width: 8, x: 1, y: 6) == (0, 0, 255))
        #expect(rgb(nNearest, width: 8, x: 6, y: 6) == (255, 255, 0))
        #expect(rgb(oNearest, width: 8, x: 6, y: 6) == (255, 255, 0))

        // 2. saveGState/restoreGState preserves interpolationQuality, and alpha=0.5 blends over white.
        let nAlpha = renderNativeUpright(width: 8, height: 8) { ctx in
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.setAlpha(0.5)
            ctx.draw(img, in: CoreGraphics.CGRect(x: 0, y: 0, width: 8, height: 8))
            ctx.restoreGState()
            #expect(ctx.interpolationQuality == .default)
        }
        let oAlpha = renderOurs(width: 8, height: 8) { ctx in
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.setAlpha(0.5)
            ctx.draw(img, in: AtomicGraphics.CGRect(x: 0, y: 0, width: 8, height: 8))
            ctx.restoreGState()
            #expect(ctx.interpolationQuality == .default)
        }
        let nTL = rgb(nAlpha, width: 8, x: 1, y: 1)
        let oTL = rgb(oAlpha, width: 8, x: 1, y: 1)
        #expect(abs(nTL.0 - oTL.0) <= 2 && abs(nTL.1 - oTL.1) <= 2 && abs(nTL.2 - oTL.2) <= 2)
        #expect(oTL.0 == 255 && abs(oTL.1 - 127) <= 2 && abs(oTL.2 - 127) <= 2)

        // 3. Linear interpolation blends neighbors in the center instead of hard step.
        let oLinear = renderOurs(width: 8, height: 8) { ctx in
            ctx.interpolationQuality = .low
            ctx.draw(img, in: AtomicGraphics.CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let cMid = rgb(oLinear, width: 8, x: 3, y: 3)
        #expect(cMid.0 > 40 && cMid.0 < 230)
        #expect(cMid.1 > 20 && cMid.1 < 230)

        // 4. Transform: 90-degree rotation around center moves top-left RED to top-right.
        let oRot = renderOurs(width: 16, height: 16) { ctx in
            ctx.interpolationQuality = .none
            ctx.translateBy(x: 8, y: 8)
            ctx.rotate(by: .pi / 2)
            ctx.draw(img, in: AtomicGraphics.CGRect(x: -4, y: -4, width: 8, height: 8))
        }
        // In Y-down, +pi/2 rotates (-2, -2) [RED] to (+2, -2) -> device (10, 6).
        #expect(rgb(oRot, width: 16, x: 10, y: 6) == (255, 0, 0))
        // And (+2, -2) [GREEN] rotates to (+2, +2) -> device (10, 10).
        #expect(rgb(oRot, width: 16, x: 10, y: 10) == (0, 255, 0))
    }
}
#endif
