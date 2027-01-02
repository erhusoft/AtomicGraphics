#if os(Windows)
import Foundation
#endif

extension CGPath {
    /// Tests the filled area using the selected winding rule. Open contours are implicitly closed.
    /// Curves use the same polyline approximation as the software renderer.
    public func contains(_ point: CGPoint, evenOdd: Bool = false) -> Bool {
        var winding = 0
        for contour in flattenedSubpaths() where contour.count >= 3 {
            guard let last = contour.last else { continue }
            var start = last
            for end in contour {
                defer { start = end }
                let upward = start.y <= point.y && end.y > point.y
                let downward = end.y <= point.y && start.y > point.y
                guard upward || downward else { continue }
                let t = (point.y - start.y) / (end.y - start.y)
                let crossing = start.x + t * (end.x - start.x)
                if crossing > point.x {
                    winding += upward ? 1 : -1
                }
            }
        }
        return evenOdd ? winding % 2 != 0 : winding != 0
    }

    func flattenedSubpaths() -> [[CGPoint]] {
        let curveSteps = 12
        var subpaths: [[CGPoint]] = []
        var points: [CGPoint] = []
        var currentPoint: CGPoint?
        var startPoint: CGPoint?

        for element in elements {
            switch element {
            case .moveToPoint(let point):
                if !points.isEmpty {
                    subpaths.append(points)
                }
                points = [point]
                currentPoint = point
                startPoint = point
            case .addLineToPoint(let point):
                guard let previous = currentPoint else { continue }
                if points.isEmpty { points.append(previous) }
                points.append(point)
                currentPoint = point
            case .addQuadCurveToPoint(let control, let point):
                guard let start = currentPoint else { continue }
                if points.isEmpty { points.append(start) }
                for step in 1...curveSteps {
                    let t = Double(step) / Double(curveSteps)
                    let inverse = 1 - t
                    points.append(CGPoint(
                        x: inverse * inverse * start.x + 2 * inverse * t * control.x + t * t * point.x,
                        y: inverse * inverse * start.y + 2 * inverse * t * control.y + t * t * point.y
                    ))
                }
                currentPoint = point
            case .addCurveToPoint(let control1, let control2, let point):
                guard let start = currentPoint else { continue }
                if points.isEmpty { points.append(start) }
                for step in 1...curveSteps {
                    let t = Double(step) / Double(curveSteps)
                    let inverse = 1 - t
                    points.append(CGPoint(
                        x: inverse * inverse * inverse * start.x
                            + 3 * inverse * inverse * t * control1.x
                            + 3 * inverse * t * t * control2.x
                            + t * t * t * point.x,
                        y: inverse * inverse * inverse * start.y
                            + 3 * inverse * inverse * t * control1.y
                            + 3 * inverse * t * t * control2.y
                            + t * t * t * point.y
                    ))
                }
                currentPoint = point
            case .closeSubpath:
                if let startPoint, points.last != startPoint {
                    points.append(startPoint)
                }
                if !points.isEmpty {
                    subpaths.append(points)
                }
                points = []
                currentPoint = startPoint
            }
        }

        if !points.isEmpty {
            subpaths.append(points)
        }
        return subpaths
    }
}
