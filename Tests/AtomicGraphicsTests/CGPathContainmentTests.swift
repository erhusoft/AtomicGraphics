import AtomicGraphics
import Testing

@Test func pathContainmentUsesBothFillRules() {
    let path = AtomicGraphics.CGPath(rect: .init(x: 0, y: 0, width: 20, height: 20))
    path.addEllipse(in: .init(x: 4, y: 4, width: 12, height: 12))
    #expect(path.contains(.init(x: 2, y: 2), evenOdd: true))
    #expect(path.contains(.init(x: 10, y: 10)))
    #expect(!path.contains(.init(x: 10, y: 10), evenOdd: true))
    #expect(!path.contains(.init(x: 23, y: 10)))
}

@Test func pathContainmentClosesOpenCurvedContours() {
    let path = AtomicGraphics.CGPath()
    path.move(to: .init(x: 0, y: 0))
    path.addQuadCurve(to: .init(x: 20, y: 0), control: .init(x: 10, y: 20))
    #expect(path.contains(.init(x: 10, y: 5)))
    #expect(!path.contains(.init(x: 10, y: 12)))
}
