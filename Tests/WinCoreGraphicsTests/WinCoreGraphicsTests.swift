import Testing
import WinCoreGraphics

@Suite("WinCoreGraphicsTests")
struct WinCoreGraphicsTests {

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
        ctx.setFillColor(.red)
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
        var dummyHwnd: Int = 1234
        withUnsafeMutablePointer(to: &dummyHwnd) { ptr in
            let dummyPtr = UnsafeMutableRawPointer(ptr)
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
        var dummyHwnd: Int = 5678
        withUnsafeMutablePointer(to: &dummyHwnd) { ptr in
            let dummyPtr = UnsafeMutableRawPointer(ptr)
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

            let success = target.endDraw()
            #expect(success == true)
            #expect(target.isDrawing == false)
        }
    }
}
