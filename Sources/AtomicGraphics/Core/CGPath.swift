import Foundation

/// A path of lines and curves (`CoreGraphics.CGPath`). Unlike the one of Apple, this one can also be added to.
public class CGPath: Equatable, @unchecked Sendable {
    public static func == (lhs: CGPath, rhs: CGPath) -> Bool {
        lhs.elements == rhs.elements
    }

    public enum Element: Equatable, Sendable {
        case moveToPoint(CGPoint)
        case addLineToPoint(CGPoint)
        case addQuadCurveToPoint(control: CGPoint, point: CGPoint)
        case addCurveToPoint(control1: CGPoint, control2: CGPoint, point: CGPoint)
        case closeSubpath
    }

    public private(set) var elements: [Element] = []

    /// Fill rule carried by a recorded `CGContext.fillPath(_:using:)` command.
    internal var fillRule: CGPathFillRule = .winding

    public init() {}

    public init(rect: CGRect) {
        addRect(rect)
    }

    public convenience init(roundedRect rect: CGRect, cornerWidth: Double, cornerHeight: Double, transform: CGAffineTransform? = nil) {
        self.init()
        addRoundedRect(in: rect, cornerWidth: cornerWidth, cornerHeight: cornerHeight)
    }

    public init(ellipseIn rect: CGRect) {
        addEllipse(in: rect)
    }

    public func move(to point: CGPoint) {
        elements.append(.moveToPoint(point))
    }

    public func addLine(to point: CGPoint) {
        elements.append(.addLineToPoint(point))
    }

    public func addQuadCurve(to point: CGPoint, control: CGPoint) {
        elements.append(.addQuadCurveToPoint(control: control, point: point))
    }

    public func addCurve(to point: CGPoint, control1: CGPoint, control2: CGPoint) {
        elements.append(.addCurveToPoint(control1: control1, control2: control2, point: point))
    }

    public func closeSubpath() {
        elements.append(.closeSubpath)
    }

    public func addRect(_ rect: CGRect) {
        move(to: rect.origin)
        addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        closeSubpath()
    }

    public func addRoundedRect(in rect: CGRect, cornerWidth: Double, cornerHeight: Double) {
        let cw = min(cornerWidth, rect.width / 2)
        let ch = min(cornerHeight, rect.height / 2)
        move(to: CGPoint(x: rect.minX + cw, y: rect.minY))
        addLine(to: CGPoint(x: rect.maxX - cw, y: rect.minY))
        addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + ch), control: CGPoint(x: rect.maxX, y: rect.minY))
        addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - ch))
        addQuadCurve(to: CGPoint(x: rect.maxX - cw, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        addLine(to: CGPoint(x: rect.minX + cw, y: rect.maxY))
        addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - ch), control: CGPoint(x: rect.minX, y: rect.maxY))
        addLine(to: CGPoint(x: rect.minX, y: rect.minY + ch))
        addQuadCurve(to: CGPoint(x: rect.minX + cw, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        closeSubpath()
    }

    public func addEllipse(in rect: CGRect) {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let rx = rect.width / 2
        let ry = rect.height / 2
        let c = 0.5522847498307935
        let ox = rx * c
        let oy = ry * c

        move(to: CGPoint(x: center.x - rx, y: center.y))
        addCurve(to: CGPoint(x: center.x, y: center.y - ry), control1: CGPoint(x: center.x - rx, y: center.y - oy), control2: CGPoint(x: center.x - ox, y: center.y - ry))
        addCurve(to: CGPoint(x: center.x + rx, y: center.y), control1: CGPoint(x: center.x + ox, y: center.y - ry), control2: CGPoint(x: center.x + rx, y: center.y - oy))
        addCurve(to: CGPoint(x: center.x, y: center.y + ry), control1: CGPoint(x: center.x + rx, y: center.y + oy), control2: CGPoint(x: center.x + ox, y: center.y + ry))
        addCurve(to: CGPoint(x: center.x - rx, y: center.y), control1: CGPoint(x: center.x - ox, y: center.y + ry), control2: CGPoint(x: center.x - rx, y: center.y + oy))
        closeSubpath()
    }

    /// Returns a copy of the path with every point and control point transformed by `transform`.
    public func transformed(by transform: CGAffineTransform) -> CGPath {
        let result = CGPath()
        result.fillRule = fillRule
        if transform.isIdentity {
            result.elements = elements
            return result
        }
        result.elements.reserveCapacity(elements.count)
        for element in elements {
            switch element {
            case .moveToPoint(let pt):
                result.elements.append(.moveToPoint(pt.applying(transform)))
            case .addLineToPoint(let pt):
                result.elements.append(.addLineToPoint(pt.applying(transform)))
            case .addQuadCurveToPoint(let control, let pt):
                result.elements.append(.addQuadCurveToPoint(control: control.applying(transform), point: pt.applying(transform)))
            case .addCurveToPoint(let c1, let c2, let pt):
                result.elements.append(.addCurveToPoint(control1: c1.applying(transform), control2: c2.applying(transform), point: pt.applying(transform)))
            case .closeSubpath:
                result.elements.append(.closeSubpath)
            }
        }
        return result
    }
}
