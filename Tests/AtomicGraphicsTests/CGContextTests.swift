import Testing
import Foundation
@testable import AtomicGraphics
#if canImport(CDirect2D)
import CDirect2D
#endif

@Suite("CGContext")
struct CGContextTests {

    @Test func concatenateAppliesNewTransformBeforeExistingCTM() {
        let ctx = CGContext(bounds: CGRect(x: 0, y: 0, width: 100, height: 100))

        // Translate(10, 20) then Scale(2, 3) => p' = (2*x + 10, 3*y + 20)
        ctx.translateBy(x: 10, y: 20)
        ctx.scaleBy(x: 2, y: 3)
        let mapped = CGPoint(x: 5, y: 6).applying(ctx.ctm)
        #expect(abs(mapped.x - 20) < 1e-9)
        #expect(abs(mapped.y - 38) < 1e-9)
        #expect(abs(ctx.ctm.a - 2) < 1e-9)
        #expect(abs(ctx.ctm.d - 3) < 1e-9)
        #expect(abs(ctx.ctm.tx - 10) < 1e-9)
        #expect(abs(ctx.ctm.ty - 20) < 1e-9)

        // Save, rotate 90 deg, check point (1, 0) -> (0, 1) in scaled space -> (10, 23), then restore.
        ctx.saveGState()
        ctx.rotate(by: .pi / 2)
        let rotated = CGPoint(x: 1, y: 0).applying(ctx.ctm)
        #expect(abs(rotated.x - 10) < 1e-9)
        #expect(abs(rotated.y - 23) < 1e-9)
        ctx.restoreGState()
        #expect(abs(ctx.ctm.a - 2) < 1e-9)
        #expect(abs(ctx.ctm.b) < 1e-9)
    }

    @Test func recordedDrawingCommandsCarryCTM() {
        let target = SoftwarePixelBufferRenderTarget(width: 60, height: 60)
        let ctx = CGContext(bounds: CGRect(x: 0, y: 0, width: 60, height: 60), renderTarget: target)

        target.beginDraw()
        target.clear(color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))

        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.saveGState()
        ctx.translateBy(x: 10, y: 15)
        ctx.scaleBy(x: 2, y: 2)
        ctx.fill(CGRect(x: 5, y: 5, width: 5, height: 5))
        ctx.restoreGState()

        // Flipped Y path fill: translate(0, 60) + scale(1, -1) puts y=10..20 at device y=40..50.
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.saveGState()
        ctx.translateBy(x: 0, y: 60)
        ctx.scaleBy(x: 1, y: -1)
        let path = CGPath(rect: CGRect(x: 5, y: 10, width: 10, height: 10))
        ctx.fillPath(path)
        ctx.restoreGState()

        ctx.flush()
        _ = target.endDraw()

        // Red rect is at [20, 30] x [25, 35].
        #expect(target.pixels[30 * 60 + 25] == 0xFFFF0000)
        #expect(target.pixels[7 * 60 + 7] == 0xFFFFFFFF)

        // Blue flipped path is at [5, 15] x [40, 50].
        #expect(target.pixels[45 * 60 + 10] == 0xFF0000FF)
        #expect(target.pixels[15 * 60 + 10] == 0xFFFFFFFF)
    }

    @Test func windingAndEvenOddPathFills() {
        let concentric = CGPath()
        concentric.move(to: CGPoint(x: 4, y: 4))
        concentric.addLine(to: CGPoint(x: 36, y: 4))
        concentric.addLine(to: CGPoint(x: 36, y: 36))
        concentric.addLine(to: CGPoint(x: 4, y: 36))
        concentric.closeSubpath()
        concentric.move(to: CGPoint(x: 12, y: 12))
        concentric.addLine(to: CGPoint(x: 28, y: 12))
        concentric.addLine(to: CGPoint(x: 28, y: 28))
        concentric.addLine(to: CGPoint(x: 12, y: 28))
        concentric.closeSubpath()

        let windingTarget = SoftwarePixelBufferRenderTarget(width: 40, height: 40)
        let windingCtx = CGContext(bounds: CGRect(x: 0, y: 0, width: 40, height: 40), renderTarget: windingTarget)
        windingTarget.beginDraw()
        windingTarget.clear(color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        windingCtx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        windingCtx.fillPath(concentric)
        windingCtx.flush()
        _ = windingTarget.endDraw()

        #expect(windingTarget.pixels[20 * 40 + 20] == 0xFFFF0000)

        let evenOddTarget = SoftwarePixelBufferRenderTarget(width: 40, height: 40)
        let evenOddCtx = CGContext(bounds: CGRect(x: 0, y: 0, width: 40, height: 40), renderTarget: evenOddTarget)
        evenOddTarget.beginDraw()
        evenOddTarget.clear(color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        evenOddCtx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        evenOddCtx.fillPath(concentric, using: .evenOdd)
        evenOddCtx.flush()
        _ = evenOddTarget.endDraw()

        #expect(evenOddTarget.pixels[20 * 40 + 20] == 0xFFFFFFFF)
        #expect(evenOddTarget.pixels[20 * 40 + 8] == 0xFFFF0000)
    }

    #if os(Windows)
    @Test func direct2DPathGeometryUsesWindingAndExactQuadCurve() {
        guard let factory = D2DFactoryCreate() else {
            Issue.record("Failed to create Direct2D factory")
            return
        }
        defer { D2DFactoryRelease(factory) }

        // 1. Same-winding concentric squares: winding fills the center, even-odd punches a hole.
        let concentric = CGPath()
        concentric.move(to: CGPoint(x: 8, y: 8))
        concentric.addLine(to: CGPoint(x: 56, y: 8))
        concentric.addLine(to: CGPoint(x: 56, y: 56))
        concentric.addLine(to: CGPoint(x: 8, y: 56))
        concentric.closeSubpath()
        concentric.move(to: CGPoint(x: 20, y: 20))
        concentric.addLine(to: CGPoint(x: 44, y: 20))
        concentric.addLine(to: CGPoint(x: 44, y: 44))
        concentric.addLine(to: CGPoint(x: 20, y: 44))
        concentric.closeSubpath()

        guard let windingGeo = D2DNativeRenderTarget.buildPathGeometry(factory: factory, path: concentric, filled: true, evenOdd: false),
              let evenOddGeo = D2DNativeRenderTarget.buildPathGeometry(factory: factory, path: concentric, filled: true, evenOdd: true) else {
            Issue.record("Failed to build Direct2D path geometries")
            return
        }
        defer {
            D2DGeometryRelease(windingGeo)
            D2DGeometryRelease(evenOddGeo)
        }
        #expect(D2DGeometryFillContainsPoint(windingGeo, D2DPoint(x: 32, y: 32)) == true)
        #expect(D2DGeometryFillContainsPoint(evenOddGeo, D2DPoint(x: 32, y: 32)) == false)
        #expect(D2DGeometryFillContainsPoint(evenOddGeo, D2DPoint(x: 14, y: 32)) == true)

        // 2. Quadratic curve arch: P0=(8, 54), Q=(32, 2), P2=(56, 54).
        // True quadratic midpoint at t=0.5 is (32, 28); buggy cubic (Q, Q, P2) bulges up to y=15.
        let arch = CGPath()
        arch.move(to: CGPoint(x: 8, y: 54))
        arch.addQuadCurve(to: CGPoint(x: 56, y: 54), control: CGPoint(x: 32, y: 2))
        arch.closeSubpath()

        guard let archGeo = D2DNativeRenderTarget.buildPathGeometry(factory: factory, path: arch, filled: true, evenOdd: false) else {
            Issue.record("Failed to build arch geometry")
            return
        }
        defer { D2DGeometryRelease(archGeo) }
        #expect(D2DGeometryFillContainsPoint(archGeo, D2DPoint(x: 32, y: 22)) == false)
        #expect(D2DGeometryFillContainsPoint(archGeo, D2DPoint(x: 32, y: 30)) == true)
    }
    #endif
}
