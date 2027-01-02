// What Core Graphics makes of a path: its outline drawn with a line, its dashes, and what is inside of two paths. On
// Windows Direct2D does it, on the Mac Core Graphics itself.
import Foundation
#if os(Windows)
import CDirect2D
#elseif canImport(CoreGraphics)
import CoreGraphics
#endif

extension CGPath {
    /// The outline of the path drawn with a line (`CoreGraphics.CGPath.copy(strokingWithWidth:lineCap:lineJoin:miterLimit:transform:)`).
    public func copy(strokingWithWidth lineWidth: CGFloat, lineCap: CGLineCap, lineJoin: CGLineJoin, miterLimit: CGFloat,
                     transform: CGAffineTransform = .identity) -> CGPath {
        #if os(Windows)
        guard lineWidth > 0 else { return CGMutablePath() }
        return Direct2DPaths.read { context, reader in
            withGeometry(rule: .winding) { geometry in
                D2DGeometryWiden(Direct2DPaths.factory, geometry, lineWidth, lineCap.rawValue, lineJoin.rawValue,
                                 miterLimit, context, reader)
            }
        }.applying(transform)
        #else
        CGPath(native: native.copy(strokingWithWidth: lineWidth, lineCap: .init(rawValue: lineCap.rawValue) ?? .butt,
                                   lineJoin: .init(rawValue: lineJoin.rawValue) ?? .miter, miterLimit: miterLimit,
                                   transform: transform.native))
        #endif
    }

    /// The parts of the path that the dashes draw: `lengths` are those of a dash and of the gap after it, again and
    /// again, starting `phase` into them (`CoreGraphics.CGPath.copy(dashingWithPhase:lengths:transform:)`).
    public func copy(dashingWithPhase phase: CGFloat, lengths: [CGFloat], transform: CGAffineTransform = .identity) -> CGPath {
        #if os(Windows)
        dashed(phase: Double(phase), lengths: lengths.map { Double($0) }).applying(transform)
        #else
        CGPath(native: native.copy(dashingWithPhase: phase, lengths: lengths.map { CoreGraphics.CGFloat($0) },
                                   transform: transform.native))
        #endif
    }

    /// The path without parts over each other (`CoreGraphics.CGPath.normalized(using:)`).
    public func normalized(using rule: CGPathFillRule = .winding) -> CGPath {
        #if os(Windows)
        Direct2DPaths.read { context, reader in
            withGeometry(rule: rule) { D2DGeometryOutline($0, context, reader) }
        }
        #else
        CGPath(native: native.normalized(using: rule.native))
        #endif
    }

    /// What is inside of either path (`CoreGraphics.CGPath.union(_:using:)`).
    public func union(_ other: CGPath, using rule: CGPathFillRule = .winding) -> CGPath {
        #if os(Windows)
        combined(with: other, mode: 0, rule: rule)
        #else
        CGPath(native: native.union(other.native, using: rule.native))
        #endif
    }

    /// What is inside of both paths (`CoreGraphics.CGPath.intersection(_:using:)`).
    public func intersection(_ other: CGPath, using rule: CGPathFillRule = .winding) -> CGPath {
        #if os(Windows)
        combined(with: other, mode: 1, rule: rule)
        #else
        CGPath(native: native.intersection(other.native, using: rule.native))
        #endif
    }

    /// What is inside of one path only (`CoreGraphics.CGPath.symmetricDifference(_:using:)`).
    public func symmetricDifference(_ other: CGPath, using rule: CGPathFillRule = .winding) -> CGPath {
        #if os(Windows)
        combined(with: other, mode: 2, rule: rule)
        #else
        CGPath(native: native.symmetricDifference(other.native, using: rule.native))
        #endif
    }

    /// What is inside of this path and outside of the other one (`CoreGraphics.CGPath.subtracting(_:using:)`).
    public func subtracting(_ other: CGPath, using rule: CGPathFillRule = .winding) -> CGPath {
        #if os(Windows)
        combined(with: other, mode: 3, rule: rule)
        #else
        CGPath(native: native.subtracting(other.native, using: rule.native))
        #endif
    }

    /// The parts of the line of this path that are inside of the other one (`CoreGraphics.CGPath.lineIntersection(_:using:)`).
    public func lineIntersection(_ other: CGPath, using rule: CGPathFillRule = .winding) -> CGPath {
        #if os(Windows)
        lineParts(inside: true, of: other, rule: rule)
        #else
        CGPath(native: native.lineIntersection(other.native, using: rule.native))
        #endif
    }

    /// The parts of the line of this path that are outside of the other one (`CoreGraphics.CGPath.lineSubtracting(_:using:)`).
    public func lineSubtracting(_ other: CGPath, using rule: CGPathFillRule = .winding) -> CGPath {
        #if os(Windows)
        lineParts(inside: false, of: other, rule: rule)
        #else
        CGPath(native: native.lineSubtracting(other.native, using: rule.native))
        #endif
    }

    /// The same path with each of its points moved by `transform`.
    func applying(_ transform: CGAffineTransform) -> CGPath {
        guard transform != .identity else { return self }
        let result = CGMutablePath()
        for element in elements {
            switch element {
            case let .moveToPoint(p): result.move(to: p.applying(transform))
            case let .addLineToPoint(p): result.addLine(to: p.applying(transform))
            case let .addQuadCurveToPoint(c, p): result.addQuadCurve(to: p.applying(transform), control: c.applying(transform))
            case let .addCurveToPoint(a, b, p):
                result.addCurve(to: p.applying(transform), control1: a.applying(transform), control2: b.applying(transform))
            case .closeSubpath: result.closeSubpath()
            }
        }
        return result
    }
}

// MARK: - Lines

extension CGPath {
    /// A part of the path as straight lines; the first point of a closed one is also its last.
    struct Line {
        var points: [CGPoint]
        var isClosed: Bool
    }

    /// The path as straight lines, with curves cut in pieces short enough to look the same.
    func lines() -> [Line] {
        var lines: [Line] = []
        var points: [CGPoint] = []
        func add(_ point: CGPoint) {
            if let last = points.last, last.squaredDistance(to: point) < 1e-18 { return }
            points.append(point)
        }
        func finish(isClosed: Bool = false) {
            if !points.isEmpty { lines.append(Line(points: points, isClosed: isClosed && points.count > 2)) }
            points = []
        }
        func addCurve(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) {
            let length = a.squaredDistance(to: b).squareRoot() + b.squaredDistance(to: c).squareRoot()
                + c.squaredDistance(to: d).squareRoot()
            let count = min(200, max(8, Int(length.squareRoot() * 2)))
            for step in 1...count {
                let t = Double(step) / Double(count), u = 1 - t
                add(CGPoint(x: u * u * u * a.x + 3 * u * u * t * b.x + 3 * u * t * t * c.x + t * t * t * d.x,
                            y: u * u * u * a.y + 3 * u * u * t * b.y + 3 * u * t * t * c.y + t * t * t * d.y))
            }
        }
        for element in elements {
            switch element {
            case let .moveToPoint(p):
                finish()
                add(p)
            case let .addLineToPoint(p): add(p)
            case let .addQuadCurveToPoint(c, p):
                let start = points.last ?? c
                addCurve(start, start.mixed(with: c, by: 2.0 / 3), p.mixed(with: c, by: 2.0 / 3), p)
            case let .addCurveToPoint(a, b, p): addCurve(points.last ?? a, a, b, p)
            case .closeSubpath:
                guard let first = points.first else { continue }
                add(first)
                finish(isClosed: true)
                add(first)
            }
        }
        // What is left after closing is only the place where another part would begin.
        if points.count == 1, lines.last?.isClosed == true { points = [] }
        finish()
        return lines
    }

    /// The parts of the lines that the dashes draw.
    func dashed(phase: Double, lengths dashes: [Double]) -> CGPath {
        let result = CGMutablePath()
        guard dashes.reduce(0, +) > 0, dashes.allSatisfy({ $0 >= 0 }) else {
            for line in lines() { result.add(line) }
            return result
        }
        let lengths = dashes.count % 2 == 0 ? dashes : dashes + dashes
        let period = lengths.reduce(0, +)
        for line in lines() where line.points.count > 1 {
            var index = 0
            var left = phase.truncatingRemainder(dividingBy: period)
            if left < 0 { left += period }
            while left >= lengths[index] {
                left -= lengths[index]
                index = (index + 1) % lengths.count
            }
            left = lengths[index] - left
            var dash = index % 2 == 0 ? [line.points[0]] : []
            for (a, b) in zip(line.points, line.points.dropFirst()) {
                let length = a.squaredDistance(to: b).squareRoot()
                var done = 0.0
                while length - done > left {
                    done += left
                    let p = a.mixed(with: b, by: done / length)
                    if index % 2 == 0 {
                        result.add(Line(points: dash + [p], isClosed: false))
                        dash = []
                    } else {
                        dash = [p]
                    }
                    index = (index + 1) % lengths.count
                    left = lengths[index]
                }
                left -= length - done
                if index % 2 == 0 { dash.append(b) }
            }
            if dash.count > 1 { result.add(Line(points: dash, isClosed: false)) }
        }
        return result
    }

    /// The parts of the lines of this path that are inside of `other`, or outside of it.
    func lineParts(inside: Bool, of other: CGPath, rule: CGPathFillRule) -> CGPath {
        // The edges of the other one; what it fills is closed even where its lines are not.
        let edges = other.lines().flatMap { line -> [(CGPoint, CGPoint)] in
            guard let first = line.points.first, let last = line.points.last else { return [] }
            return Array(zip(line.points, line.points.dropFirst())) + [(last, first)]
        }
        func isInside(_ p: CGPoint) -> Bool {
            var winding = 0
            for (a, b) in edges {
                let upward = a.y <= p.y && b.y > p.y, downward = b.y <= p.y && a.y > p.y
                guard upward || downward else { continue }
                if a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x) > p.x { winding += upward ? 1 : -1 }
            }
            return rule == .evenOdd ? winding % 2 != 0 : winding != 0
        }
        let result = CGMutablePath()
        for line in lines() where line.points.count > 1 {
            var isDrawing = false
            for (a, b) in zip(line.points, line.points.dropFirst()) {
                let (dx, dy) = (b.x - a.x, b.y - a.y)
                var cuts: [Double] = [0, 1]
                for (c, d) in edges {
                    let (ex, ey) = (d.x - c.x, d.y - c.y)
                    let denominator = dx * ey - dy * ex
                    guard abs(denominator) > 1e-12 else { continue }
                    let t = ((c.x - a.x) * ey - (c.y - a.y) * ex) / denominator
                    let s = ((c.x - a.x) * dy - (c.y - a.y) * dx) / denominator
                    if t > 0, t < 1, s >= 0, s <= 1 { cuts.append(t) }
                }
                cuts.sort()
                for (t0, t1) in zip(cuts, cuts.dropFirst()) where t1 - t0 > 1e-12 {
                    guard isInside(a.mixed(with: b, by: (t0 + t1) / 2)) == inside else {
                        isDrawing = false
                        continue
                    }
                    if !isDrawing { result.move(to: a.mixed(with: b, by: t0)) }
                    result.addLine(to: a.mixed(with: b, by: t1))
                    isDrawing = true
                }
            }
        }
        return result
    }

    private func add(_ line: Line) {
        guard let first = line.points.first else { return }
        move(to: first)
        for point in line.points.dropFirst().dropLast(line.isClosed ? 1 : 0) { addLine(to: point) }
        if line.isClosed { closeSubpath() }
    }
}

private extension CGPoint {
    func mixed(with other: CGPoint, by amount: Double) -> CGPoint {
        CGPoint(x: x + (other.x - x) * amount, y: y + (other.y - y) * amount)
    }
}

#if os(Windows)
// MARK: - Direct2D

private enum Direct2DPaths {
    nonisolated(unsafe) static let factory = D2DFactoryCreate()

    /// A path made of what `make` hands to the reader it is given.
    static func read(_ make: (UnsafeMutableRawPointer, D2DPathReader) -> Bool) -> CGPath {
        let result = CGMutablePath()
        let reader: D2DPathReader = { context, kind, points in
            guard let context else { return }
            let path = Unmanaged<CGMutablePath>.fromOpaque(context).takeUnretainedValue()
            func point(_ index: Int) -> CGPoint { CGPoint(x: points![index].x, y: points![index].y) }
            switch kind {
            case 0: path.move(to: point(0))
            case 1: path.addLine(to: point(0))
            case 2: path.addCurve(to: point(2), control1: point(0), control2: point(1))
            default: path.closeSubpath()
            }
        }
        let made = withExtendedLifetime(result) { make(Unmanaged.passUnretained(result).toOpaque(), reader) }
        return made ? result : CGMutablePath()
    }
}

extension CGPath {
    /// The path as a geometry of Direct2D, for the time of `body`.
    fileprivate func withGeometry(rule: CGPathFillRule, _ body: (D2DGeometryRef) -> Bool) -> Bool {
        guard let geometry = D2DPathGeometryCreate(Direct2DPaths.factory) else { return false }
        defer { D2DGeometryRelease(geometry) }
        guard let sink = D2DPathGeometryOpen(geometry) else { return false }
        D2DGeometrySinkSetFillMode(sink, rule == .evenOdd)
        var current: CGPoint?
        var start = CGPoint(x: 0, y: 0)
        func d2d(_ p: CGPoint) -> D2DPoint { D2DPoint(x: p.x, y: p.y) }
        func begin(at point: CGPoint) {
            if current != nil { D2DGeometrySinkEndFigure(sink, false) }
            D2DGeometrySinkBeginFigure(sink, d2d(point), true)
            current = point
            start = point
        }
        func startIfNeeded(_ point: CGPoint) { if current == nil { begin(at: point) } }
        for element in elements {
            switch element {
            case let .moveToPoint(p): begin(at: p)
            case let .addLineToPoint(p):
                startIfNeeded(start)
                D2DGeometrySinkAddLine(sink, d2d(p))
                current = p
            case let .addQuadCurveToPoint(c, p):
                startIfNeeded(start)
                let from = current ?? start
                D2DGeometrySinkAddBezier(sink, d2d(from.mixed(with: c, by: 2.0 / 3)), d2d(p.mixed(with: c, by: 2.0 / 3)), d2d(p))
                current = p
            case let .addCurveToPoint(a, b, p):
                startIfNeeded(start)
                D2DGeometrySinkAddBezier(sink, d2d(a), d2d(b), d2d(p))
                current = p
            case .closeSubpath:
                guard current != nil else { continue }
                D2DGeometrySinkEndFigure(sink, true)
                current = nil
            }
        }
        if current != nil { D2DGeometrySinkEndFigure(sink, false) }
        D2DGeometrySinkClose(sink)
        D2DGeometrySinkRelease(sink)
        return body(geometry)
    }

    fileprivate func combined(with other: CGPath, mode: Int32, rule: CGPathFillRule) -> CGPath {
        Direct2DPaths.read { context, reader in
            withGeometry(rule: rule) { geometry in
                other.withGeometry(rule: rule) { D2DGeometryCombine(geometry, $0, mode, context, reader) }
            }
        }
    }
}
#elseif canImport(CoreGraphics)
// MARK: - Core Graphics

extension CGPath {
    /// The path of Core Graphics with the same elements.
    var native: CoreGraphics.CGPath {
        let path = CoreGraphics.CGMutablePath()
        for element in elements {
            switch element {
            case let .moveToPoint(p): path.move(to: p.platformValue)
            case let .addLineToPoint(p): path.addLine(to: p.platformValue)
            case let .addQuadCurveToPoint(c, p): path.addQuadCurve(to: p.platformValue, control: c.platformValue)
            case let .addCurveToPoint(a, b, p):
                path.addCurve(to: p.platformValue, control1: a.platformValue, control2: b.platformValue)
            case .closeSubpath: path.closeSubpath()
            }
        }
        return path
    }

    /// The path with the elements of one of Core Graphics.
    convenience init(native: CoreGraphics.CGPath) {
        self.init()
        native.applyWithBlock { element in
            let points = element.pointee.points
            func point(_ index: Int) -> CGPoint { CGPoint(platformValue: points[index]) }
            switch element.pointee.type {
            case .moveToPoint: move(to: point(0))
            case .addLineToPoint: addLine(to: point(0))
            case .addQuadCurveToPoint: addQuadCurve(to: point(1), control: point(0))
            case .addCurveToPoint: addCurve(to: point(2), control1: point(0), control2: point(1))
            case .closeSubpath: closeSubpath()
            @unknown default: break
            }
        }
    }
}

private extension CGPathFillRule {
    var native: CoreGraphics.CGPathFillRule { self == .evenOdd ? .evenOdd : .winding }
}

private extension CGAffineTransform {
    var native: CoreGraphics.CGAffineTransform {
        CoreGraphics.CGAffineTransform(a: a, b: b, c: c, d: d, tx: tx, ty: ty)
    }
}
#endif
