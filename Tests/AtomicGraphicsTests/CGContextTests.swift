import Testing
@testable import AtomicGraphics
#if canImport(CDirect2D)
import CDirect2D
#endif
#if os(Windows)
import Foundation
import WinSDK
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

    @Test func direct2DNativeTargetDrawsGlyphRunWithoutError() {
        guard let font = CGFont("Segoe UI") ?? CGFont("Arial") else {
            Issue.record("Expected system font on Windows")
            return
        }
        let glyphA = font.glyph(for: "A")
        let glyphB = font.glyph(for: "B")
        #expect(glyphA != 0)
        #expect(glyphB != 0)

        let window = "STATIC".withCString(encodedAs: UTF16.self) {
            CreateWindowExW(0, $0, nil, 0, 0, 0, 200, 100, nil, nil, GetModuleHandleW(nil), nil)
        }
        guard let window else {
            Issue.record("Failed to create test window")
            return
        }
        defer { DestroyWindow(window) }
        guard let target = D2DNativeRenderTarget(hwnd: UnsafeMutableRawPointer(window), size: CGSize(width: 200, height: 100)) else {
            Issue.record("Failed to create D2DNativeRenderTarget")
            return
        }
        let ctx = CGContext(bounds: CGRect(x: 0, y: 0, width: 200, height: 100), renderTarget: target)
        target.beginDraw()
        target.clear(color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.setFont(font)
        ctx.setFontSize(18)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: 10, y: 40)
        ctx.showGlyphs([glyphA, glyphB], at: [CGPoint(x: 0, y: 0), CGPoint(x: 12, y: 0)])
        ctx.flush()
        #expect(target.endDraw() == true)
    }
    #endif

    @Test func textMatrixAndShowGlyphsPreserveOrderAndTransforms() {
        final class RecordingBackend: D2DRenderTargetBackend, @unchecked Sendable {
            var size = CGSize(width: 100, height: 100)
            var isDrawing = true
            var log: [String] = []
            var recordedRuns: [CGContext.GlyphRunCommand] = []
            func beginDraw() { isDrawing = true }
            func endDraw() -> Bool { isDrawing = false; return true }
            func clear(color: CGColor) {}
            func resize(size: CGSize) { self.size = size }
            func execute(commands: [CGContext.DrawingCommand]) {
                log.append("cmds:\(commands.count)")
            }
            func drawGlyphRun(_ run: CGContext.GlyphRunCommand) {
                log.append("glyphs:\(run.glyphs.count)")
                recordedRuns.append(run)
            }
        }

        let backend = RecordingBackend()
        let ctx = CGContext(bounds: CGRect(x: 0, y: 0, width: 100, height: 100), renderTarget: backend)
        let font = CGFont(nativeFace: nil, fullName: "TestFont")

        ctx.setFillColor(CGColor(red: 0.2, green: 0.3, blue: 0.4, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 10))

        ctx.saveGState()
        ctx.translateBy(x: 10, y: 50)
        ctx.setFont(font)
        ctx.setFontSize(14)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: 4, y: -6)
        ctx.showGlyphs([65, 66], at: [CGPoint(x: 0, y: 0), CGPoint(x: 8, y: 0)])
        ctx.restoreGState()

        // font/fontSize are restored by restoreGState, while textMatrix/textPosition persist.
        #expect(ctx.font == nil)
        #expect(ctx.fontSize == 12.0)
        #expect(abs(ctx.textPosition.x - 4) < 1e-9)
        #expect(abs(ctx.textPosition.y - (-6)) < 1e-9)

        ctx.fill(CGRect(x: 30, y: 30, width: 10, height: 10))

        ctx.execute(on: backend, translatedBy: CGPoint(x: 100, y: 200))
        #expect(backend.log == ["cmds:1", "glyphs:2", "cmds:1"])
        #expect(backend.recordedRuns.count == 1)
        if let run = backend.recordedRuns.first {
            // textMatrix(scale(1, -1), t(4, -6)) * ctm(t(10, 50)) * offset(100, 200)
            // => a=1, d=-1, tx=114, ty=244
            #expect(abs(run.transform.a - 1) < 1e-9)
            #expect(abs(run.transform.d - (-1)) < 1e-9)
            #expect(abs(run.transform.tx - 114) < 1e-9)
            #expect(abs(run.transform.ty - 244) < 1e-9)
            #expect(run.fontSize == 14)
        }
    }

    @Test func thinOutlineWithHolesPreservesSubpixelHorizontalBars() {
        // Reproduces the Segoe Fluent Icons folder glyph (0.764 px stroke at y=[5.654, 6.418]
        // and y=[15.582, 16.346]) where single-center scanline sampling drops entire bars.
        let w = 24, h = 22
        let stroke = 0.764
        let p = CGPath()
        p.move(to: CGPoint(x: 3.0, y: 5.654))
        p.addLine(to: CGPoint(x: 10.5, y: 5.654))
        p.addLine(to: CGPoint(x: 12.0, y: 7.9))
        p.addLine(to: CGPoint(x: 21.0, y: 7.9))
        p.addLine(to: CGPoint(x: 21.0, y: 16.346))
        p.addLine(to: CGPoint(x: 3.0, y: 16.346))
        p.closeSubpath()
        // Tab hole (opposite winding)
        p.move(to: CGPoint(x: 3.0 + stroke, y: 5.654 + stroke))
        p.addLine(to: CGPoint(x: 3.0 + stroke, y: 7.9 - stroke * 0.5))
        p.addLine(to: CGPoint(x: 10.5 - stroke, y: 7.9 - stroke * 0.5))
        p.addLine(to: CGPoint(x: 10.5 - stroke, y: 5.654 + stroke))
        p.closeSubpath()
        // Body hole (opposite winding)
        p.move(to: CGPoint(x: 3.0 + stroke, y: 7.9 + stroke * 0.5))
        p.addLine(to: CGPoint(x: 3.0 + stroke, y: 16.346 - stroke))
        p.addLine(to: CGPoint(x: 21.0 - stroke, y: 16.346 - stroke))
        p.addLine(to: CGPoint(x: 21.0 - stroke, y: 7.9 + stroke * 0.5))
        p.closeSubpath()

        let target = SoftwarePixelBufferRenderTarget(width: w, height: h)
        let ctx = CGContext(bounds: CGRect(x: 0, y: 0, width: Double(w), height: Double(h)), renderTarget: target)
        target.beginDraw()
        target.clear(color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fillPath(p, using: .winding)
        ctx.flush()
        _ = target.endDraw()

        func darkness(_ x: Int, _ y: Int) -> Int {
            255 - Int((target.pixels[y * w + x] >> 16) & 0xFF)
        }

        // Top tab bar and bottom bar must have continuous coverage across every column.
        for x in 5...9 {
            #expect(darkness(x, 5) + darkness(x, 6) > 120)
        }
        for x in 5...19 {
            #expect(darkness(x, 15) + darkness(x, 16) > 120)
        }
        // Left and right vertical walls must have continuous coverage.
        for y in 8...14 {
            #expect(darkness(3, y) > 120)
            #expect(darkness(20, y) > 120)
        }
        // Interior body hole remains untouched white.
        #expect(target.pixels[12 * w + 12] == 0xFFFFFFFF)
    }

    @Test func antialiasAndFontSmoothingStateFollowsCoreGraphicsRules() {
        let ctx = CGContext(bounds: CGRect(x: 0, y: 0, width: 32, height: 32))
        #expect(ctx.effectiveAntialiasState == .default)

        // should* flags are saved and restored by saveGState/restoreGState.
        ctx.saveGState()
        ctx.setShouldAntialias(false)
        ctx.setShouldSmoothFonts(false)
        ctx.setShouldSubpixelPositionFonts(false)
        ctx.setShouldSubpixelQuantizeFonts(false)
        #expect(ctx.effectiveAntialiasState == CGContext.AntialiasState(
            antialiasing: false,
            fontSmoothing: false,
            fontSubpixelPositioning: false,
            fontSubpixelQuantization: false
        ))
        ctx.restoreGState()
        #expect(ctx.effectiveAntialiasState == .default)

        // allows* flags persist across restoreGState.
        ctx.saveGState()
        ctx.setAllowsAntialiasing(false)
        ctx.setAllowsFontSmoothing(false)
        ctx.setAllowsFontSubpixelPositioning(false)
        ctx.setAllowsFontSubpixelQuantization(false)
        ctx.restoreGState()
        #expect(ctx.effectiveAntialiasState == CGContext.AntialiasState(
            antialiasing: false,
            fontSmoothing: false,
            fontSubpixelPositioning: false,
            fontSubpixelQuantization: false
        ))

        // Software rasterizer honors aliased vs antialiased fillPath.
        let triangle = CGPath()
        triangle.move(to: CGPoint(x: 4, y: 4))
        triangle.addLine(to: CGPoint(x: 28, y: 12))
        triangle.addLine(to: CGPoint(x: 10, y: 28))
        triangle.closeSubpath()

        func countGray(_ antialias: Bool) -> (gray: Int, black: Int) {
            let t = SoftwarePixelBufferRenderTarget(width: 32, height: 32)
            let c = CGContext(bounds: CGRect(x: 0, y: 0, width: 32, height: 32), renderTarget: t)
            t.beginDraw()
            t.clear(color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            c.setShouldAntialias(antialias)
            c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            c.fillPath(triangle)
            c.flush()
            _ = t.endDraw()
            var gray = 0, black = 0
            for px in t.pixels {
                let r = (px >> 16) & 0xFF
                if r == 0 { black += 1 }
                else if r < 255 { gray += 1 }
            }
            return (gray, black)
        }

        let aliased = countGray(false)
        let smooth = countGray(true)
        #expect(aliased.gray == 0 && aliased.black > 100)
        #expect(smooth.gray > 30 && smooth.black > 100)
    }

    #if os(Windows)
    @Test func direct2DHonorsAntialiasAndTextAntialiasModes() {
        let triangle = CGPath()
        triangle.move(to: CGPoint(x: 4, y: 4))
        triangle.addLine(to: CGPoint(x: 28, y: 12))
        triangle.addLine(to: CGPoint(x: 10, y: 28))
        triangle.closeSubpath()

        func renderD2D(antialias: Bool, drawText: Bool) -> (gray: Int, black: Int) {
            guard let target = D2DNativeRenderTarget(offscreenSize: CGSize(width: 48, height: 32)) else {
                Issue.record("Failed to create offscreen Direct2D target")
                return (0, 0)
            }
            let ctx = CGContext(bounds: CGRect(x: 0, y: 0, width: 48, height: 32), renderTarget: target)
            target.beginDraw()
            target.clear(color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.setShouldAntialias(antialias)
            ctx.setShouldSmoothFonts(false)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            if drawText {
                if let font = CGFont("Segoe UI") ?? CGFont("Arial") {
                    let gA = font.glyph(for: "A")
                    let gO = font.glyph(for: "O")
                    ctx.setFont(font)
                    ctx.setFontSize(22)
                    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                    ctx.textPosition = CGPoint(x: 4, y: 24)
                    ctx.showGlyphs([gA, gO], at: [CGPoint(x: 0, y: 0), CGPoint(x: 16, y: 0)])
                }
            } else {
                ctx.fillPath(triangle)
            }
            ctx.flush()
            #expect(target.endDraw() == true)
            guard let bgra = target.readOffscreenBGRA() else {
                Issue.record("Failed to read WIC offscreen pixels")
                return (0, 0)
            }
            var gray = 0, black = 0
            for i in stride(from: 0, to: bgra.count, by: 4) {
                let r = bgra[i + 2]
                if r == 0 { black += 1 }
                else if r < 255 { gray += 1 }
            }
            return (gray, black)
        }

        let d2dAliased = renderD2D(antialias: false, drawText: false)
        let d2dSmooth = renderD2D(antialias: true, drawText: false)
        #expect(d2dAliased.gray == 0 && d2dAliased.black > 100)
        #expect(d2dSmooth.gray > 20 && d2dSmooth.black > 100)

        let textAliased = renderD2D(antialias: false, drawText: true)
        let textGrayscale = renderD2D(antialias: true, drawText: true)
        #expect(textAliased.gray == 0 && textAliased.black > 30)
        #expect(textGrayscale.gray > 20)
    }

    @Test func direct2DDrawsLargeImageWithInterpolationAndTransform() throws {
        // 200x200 image (> 128x128 limit of old per-pixel fallback): top-left RED, top-right GREEN,
        // bottom-left BLUE, bottom-right YELLOW.
        let iw = 200, ih = 200
        var rgba = [UInt8](repeating: 0, count: iw * ih * 4)
        for y in 0..<ih {
            for x in 0..<iw {
                let i = (y * iw + x) * 4
                let right = x >= iw / 2
                let bottom = y >= ih / 2
                if !right && !bottom {
                    rgba[i] = 255; rgba[i + 1] = 0; rgba[i + 2] = 0; rgba[i + 3] = 255
                } else if right && !bottom {
                    rgba[i] = 0; rgba[i + 1] = 255; rgba[i + 2] = 0; rgba[i + 3] = 255
                } else if !right && bottom {
                    rgba[i] = 0; rgba[i + 1] = 0; rgba[i + 2] = 255; rgba[i + 3] = 255
                } else {
                    rgba[i] = 255; rgba[i + 1] = 255; rgba[i + 2] = 0; rgba[i + 3] = 255
                }
            }
        }
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try #require(CGDataProvider(data: Data(rgba)))
        let image = try #require(CGImage(
            width: iw, height: ih, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: iw * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ))

        let w = 220, h = 220
        let target = try #require(D2DNativeRenderTarget(offscreenSize: CGSize(width: Double(w), height: Double(h))))
        let ctx = CGContext(bounds: CGRect(x: 0, y: 0, width: Double(w), height: Double(h)), renderTarget: target)
        target.beginDraw()
        target.clear(color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.saveGState()
        ctx.translateBy(x: 10, y: 10)
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 200, height: 200))
        ctx.restoreGState()
        #expect(ctx.interpolationQuality == .default)
        ctx.flush()
        #expect(target.endDraw() == true)

        let bgra = try #require(target.readOffscreenBGRA())
        func rgb(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
            let i = (y * w + x) * 4
            return (bgra[i + 2], bgra[i + 1], bgra[i])
        }
        // Margins remain white; four quadrants of the 200x200 image land at [10..210, 10..210].
        #expect(rgb(2, 2) == (255, 255, 255))
        #expect(rgb(40, 40) == (255, 0, 0))
        #expect(rgb(180, 40) == (0, 255, 0))
        #expect(rgb(40, 180) == (0, 0, 255))
        #expect(rgb(180, 180) == (255, 255, 0))

        // Linear vs nearest on a 2x1 black/white image scaled to 16x4.
        let bwProvider = try #require(CGDataProvider(data: Data([0, 0, 0, 255, 255, 255, 255, 255])))
        let bwImage = try #require(CGImage(
            width: 2, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: bwProvider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ))
        func renderBW(_ quality: CGInterpolationQuality) throws -> Int {
            let t = try #require(D2DNativeRenderTarget(offscreenSize: CGSize(width: 16, height: 4)))
            let c = CGContext(bounds: CGRect(x: 0, y: 0, width: 16, height: 4), renderTarget: t)
            t.beginDraw()
            t.clear(color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            c.interpolationQuality = quality
            c.draw(bwImage, in: CGRect(x: 0, y: 0, width: 16, height: 4))
            c.flush()
            #expect(t.endDraw() == true)
            let p = try #require(t.readOffscreenBGRA())
            var mid = 0
            for x in 0..<16 {
                let r = p[(1 * 16 + x) * 4 + 2]
                if r > 5 && r < 250 { mid += 1 }
            }
            return mid
        }
        #expect(try renderBW(.none) == 0)
        #expect(try renderBW(.high) >= 4)
    }
    #endif
}
