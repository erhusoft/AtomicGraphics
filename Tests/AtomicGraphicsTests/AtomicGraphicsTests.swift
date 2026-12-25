import Testing
import AtomicGraphics
#if os(Windows)
import WinSDK
#endif

/// Gives a window to draw in: Direct2D asks for a real one, and the stub of the other platforms takes any pointer.
private func withTestWindow(_ body: (UnsafeMutableRawPointer) -> Void) {
    #if os(Windows)
    let window = "STATIC".withCString(encodedAs: UTF16.self) {
        CreateWindowExW(0, $0, nil, 0, 0, 0, 800, 600, nil, nil, GetModuleHandleW(nil), nil)
    }
    guard let window else {
        Issue.record("Failed to create a window")
        return
    }
    defer { DestroyWindow(window) }
    body(UnsafeMutableRawPointer(window))
    #else
    var dummy = 1234
    withUnsafeMutablePointer(to: &dummy) { body(UnsafeMutableRawPointer($0)) }
    #endif
}

@Suite("AtomicGraphicsTests")
struct AtomicGraphicsTests {

    @Test
    func testGeometryInitialization() {
        let point = CGPoint(x: 10, y: 20)
        let size = CGSize(width: 100, height: 200)
        let rect = CGRect(origin: point, size: size)

        #expect(rect.origin.x == 10)
        #expect(rect.origin.y == 20)
        #expect(rect.size.width == 100)
        #expect(rect.size.height == 200)
    }

    @Test
    func testDirect2DVirtualRenderTarget() {
        let target = D2DVirtualRenderTarget(size: CGSize(width: 800, height: 600))
        #expect(target.isDrawing == false)
        #expect(target.size.width == 800)

        target.beginDraw()
        #expect(target.isDrawing == true)

        let clearColor = CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        target.clear(color: clearColor)
        #expect(target.lastClearColor == clearColor)

        #if canImport(Darwin)
        target.executeCommands()
        #else
        let ctx = CGContext(bounds: CGRect(x: 0, y: 0, width: 800, height: 600), renderTarget: target)
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0))
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        ctx.flush()
        #endif

        #expect(target.executedCommandCount > 0)
        let success = target.endDraw()
        #expect(success == true)
        #expect(target.isDrawing == false)

        target.resize(size: CGSize(width: 1024, height: 768))
        #expect(target.size.width == 1024)
    }

    @Test
    func testDirect2DNativeRenderTargetLifecycle() {
        withTestWindow { dummyPtr in
            let nativeTarget = D2DNativeRenderTarget(hwnd: dummyPtr, size: CGSize(width: 640, height: 480))
            #expect(nativeTarget != nil)

            if let target = nativeTarget {
                #expect(target.size.width == 640)
                #expect(target.isDrawing == false)

                target.beginDraw()
                #expect(target.isDrawing == true)

                let color = CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1.0)
                target.clear(color: color)
                target.fillRectangle(CGRect(x: 10, y: 10, width: 100, height: 50), color: color)
                target.drawRectangle(CGRect(x: 10, y: 10, width: 100, height: 50), color: color, strokeWidth: 2.0)
                target.fillRoundedRectangle(CGRect(x: 120, y: 10, width: 80, height: 40), cornerRadius: 8.0, color: color)
                target.drawRoundedRectangle(CGRect(x: 120, y: 10, width: 80, height: 40), cornerRadius: 8.0, color: color, strokeWidth: 1.5)
                target.fillEllipse(in: CGRect(x: 220, y: 10, width: 60, height: 60), color: color)
                target.drawEllipse(in: CGRect(x: 220, y: 10, width: 60, height: 60), color: color, strokeWidth: 1.0)

                target.executeCommands()

                target.resize(size: CGSize(width: 800, height: 600))
                #expect(target.size.width == 800)

                let endSuccess = target.endDraw()
                #expect(endSuccess == true)
                #expect(target.isDrawing == false)
            }
        }
    }

    @Test
    func testDirect2DNativeRenderTargetPathGeometryAndShapes() {
        withTestWindow { dummyPtr in
            guard let target = D2DNativeRenderTarget(hwnd: dummyPtr, size: CGSize(width: 800, height: 600)) else {
                Issue.record("Failed to create D2DNativeRenderTarget")
                return
            }

            target.beginDraw()
            #expect(target.isDrawing == true)

            let blue = CGColor(red: 0.0, green: 0.5, blue: 1.0, alpha: 1.0)
            target.clear(color: blue)

            // Direct2D Rectangle fill & stroke
            target.fillRectangle(CGRect(x: 20, y: 20, width: 200, height: 100), color: blue)
            target.drawRectangle(CGRect(x: 20, y: 20, width: 200, height: 100), color: blue, strokeWidth: 2.0)

            // Direct2D Rounded Rectangle fill & stroke
            target.fillRoundedRectangle(CGRect(x: 240, y: 20, width: 120, height: 60), cornerRadius: 10.0, color: blue)
            target.drawRoundedRectangle(CGRect(x: 240, y: 20, width: 120, height: 60), cornerRadius: 10.0, color: blue, strokeWidth: 1.5)

            // Direct2D Ellipse fill & stroke
            target.fillEllipse(in: CGRect(x: 380, y: 20, width: 80, height: 80), color: blue)
            target.drawEllipse(in: CGRect(x: 380, y: 20, width: 80, height: 80), color: blue, strokeWidth: 1.0)

            // Direct2D Execute commands batch (FillPath & StrokePath)
            let path = CGPath(roundedRect: CGRect(x: 50, y: 50, width: 100, height: 100), cornerWidth: 8, cornerHeight: 8)
            target.execute(commands: [
                .fillRect(CGRect(x: 0, y: 0, width: 50, height: 50), blue, 1.0),
                .fillPath(path, blue, 1.0),
                .strokePath(path, blue, 2.0, 1.0),
                .drawText("Direct2D Test", CGRect(x: 10, y: 10, width: 100, height: 20), "Arial", 14, blue)
            ])

            let success = target.endDraw()
            #expect(success == true)
            #expect(target.isDrawing == false)
        }
    }

    @Test
    func testSoftwarePixelBufferRenderTargetRasterizationAndBMPExport() {
        let renderer = SoftwarePixelBufferRenderTarget(width: 100, height: 100)
        renderer.beginDraw()
        #expect(renderer.isDrawing == true)

        let red = CGColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0)
        let green = CGColor(red: 0.0, green: 1.0, blue: 0.0, alpha: 0.5)
        let blue = CGColor(red: 0.0, green: 0.0, blue: 1.0, alpha: 1.0)

        // Fondo blanco
        renderer.clear(color: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))

        renderer.execute(commands: [
            .fillRect(CGRect(x: 10, y: 10, width: 40, height: 40), red, 1.0),
            .fillRoundedRect(CGRect(x: 20, y: 20, width: 40, height: 40), 6.0, 6.0, green, 0.5),
            .fillEllipse(CGRect(x: 50, y: 50, width: 30, height: 30), blue, 1.0),
            // Out-of-bounds, negative and zero-sized shapes that occur during rapid window resize
            .fillRoundedRect(CGRect(x: -50, y: -50, width: 30, height: 30), 4.0, 4.0, red, 1.0),
            .fillRoundedRect(CGRect(x: 150, y: 150, width: 30, height: 30), 4.0, 4.0, red, 1.0),
            .fillRoundedRect(CGRect(x: 20, y: 20, width: 0, height: 40), 4.0, 4.0, red, 1.0),
            .fillRoundedRect(CGRect(x: 20, y: 20, width: 40, height: -10), 4.0, 4.0, red, 1.0),
            .fillEllipse(CGRect(x: 200, y: 200, width: 20, height: 20), red, 1.0),
            .strokeEllipse(CGRect(x: -100, y: 0, width: 20, height: 20), red, 1.0, 1.0),
            .drawText("ABC", CGRect(x: 10, y: 70, width: 30, height: 10), "System", 10.0, blue)
        ])

        let endResult = renderer.endDraw()
        #expect(endResult == true)
        #expect(renderer.isDrawing == false)

        // Pixel dentro de la caja roja pura
        let redPixel = renderer.pixels[15 * 100 + 15]
        #expect((redPixel >> 16) & 0xFF == 255) // Canal R

        // Exportación a BMP
        let bmpData = renderer.exportBMPData()
        #expect(bmpData.count == 54 + (100 * 100 * 4))
        #expect(bmpData[0] == 0x42) // 'B'
        #expect(bmpData[1] == 0x4D) // 'M'
    }

    @Test
    func testSoftwarePixelBufferFillsAndStrokesRoundedPaths() {
        let target = SoftwarePixelBufferRenderTarget(width: 20, height: 20)
        let path = CGPath(
            roundedRect: CGRect(x: 2, y: 2, width: 16, height: 16),
            cornerWidth: 4,
            cornerHeight: 4
        )
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)

        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [.fillPath(path, red, 1)])
        _ = target.endDraw()

        #expect(target.pixels[10 * 20 + 10] == 0xFFFF0000)
        #expect(target.pixels[2 * 20 + 2] == 0)

        target.beginDraw()
        target.clear(color: CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        target.execute(commands: [.strokePath(path, blue, 2, 1)])
        _ = target.endDraw()

        #expect(target.pixels[2 * 20 + 10] == 0xFF0000FF)
        #expect(target.pixels[10 * 20 + 10] == 0)
    }
}
