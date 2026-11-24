import Testing
@testable import WinCoreGraphics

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
}
