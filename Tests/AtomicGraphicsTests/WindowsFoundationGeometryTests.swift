#if os(Windows)
import Testing
import Foundation
import AtomicGraphics

/// Verifies that importing both `Foundation` and `AtomicGraphics` on Windows allows unqualified
/// `CGFloat`, `CGPoint`, `CGSize`, and `CGRect` without ambiguity.
@Suite("WindowsFoundationGeometry")
struct WindowsFoundationGeometryTests {

    @Test func unqualifiedCGTypesCompileWithFoundationAndAtomicGraphics() {
        let scalar: CGFloat = 12.5
        let pt: CGPoint = CGPoint(x: scalar, y: 25.0)
        let sz: CGSize = CGSize(width: 100, height: 40)
        let rect: CGRect = CGRect(origin: pt, size: sz)

        #expect(rect.minX == 12.5)
        #expect(rect.maxX == 112.5)
        #expect(rect.width == 100.0)
        #expect(Double(rect.width) == Double(100.0))
        #expect(rect.centeredSquare.width == 40)
        #expect(rect.centeredSquare.height == 40)
        #expect(pt.applying(CGAffineTransform(translationX: 5, y: -5)) == CGPoint(x: 17.5, y: 20.0))
        #expect(pt.squaredDistance(to: CGPoint(x: 15.5, y: 29.0)) == 25.0)

        // Confirm identity with Foundation's types (no conversion wrapper needed).
        let fScalar: Foundation.CGFloat = scalar
        let fPoint: Foundation.CGPoint = pt
        let fSize: Foundation.CGSize = sz
        let fRect: Foundation.CGRect = rect
        #expect(fScalar == scalar)
        #expect(fPoint == pt)
        #expect(fSize == sz)
        #expect(fRect == rect)
    }
}
#endif
