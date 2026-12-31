import Testing
import AtomicGraphics

/// Without arguments the geometry is zero, as that of CoreGraphics.
@Suite struct GeometryZeroTests {
    @Test func theGeometryStartsAtZero() {
        #expect(CGPoint() == CGPoint(x: 0, y: 0))
        #expect(CGSize() == CGSize(width: 0, height: 0))
        #expect(CGVector() == CGVector(dx: 0, dy: 0))
        #expect(CGRect() == CGRect(x: 0, y: 0, width: 0, height: 0))
    }
}
