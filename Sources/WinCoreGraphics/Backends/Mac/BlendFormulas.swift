/// Colour formulas for blend layers. Colours are non-premultiplied RGB in 0...1 and alpha is in 0...1.
enum BlendFormulas {
    /// The separable blend function B(backdrop, source) for one channel, per the W3C spec.
    static func separable(_ mode: DrawingBlendMode, backdrop cb: Double, source cs: Double) -> Double {
        switch mode {
        case .multiply: return cb * cs
        case .screen: return cb + cs - cb * cs
        case .overlay: return hardLight(backdrop: cs, source: cb)
        case .darken: return min(cb, cs)
        case .lighten: return max(cb, cs)
        case .colorDodge:
            if cb == 0 { return 0 }
            if cs >= 1 { return 1 }
            return min(1, cb / (1 - cs))
        case .colorBurn:
            if cb >= 1 { return 1 }
            if cs <= 0 { return 0 }
            return 1 - min(1, (1 - cb) / cs)
        case .hardLight: return hardLight(backdrop: cb, source: cs)
        case .softLight:
            if cs <= 0.5 { return cb - (1 - 2 * cs) * cb * (1 - cb) }
            let d = cb <= 0.25 ? ((16 * cb - 12) * cb + 4) * cb : cb.squareRoot()
            return cb + (2 * cs - 1) * (d - cb)
        case .difference: return abs(cb - cs)
        case .exclusion: return cb + cs - 2 * cb * cs
        default: return cs
        }
    }

    private static func hardLight(backdrop cb: Double, source cs: Double) -> Double {
        if cs <= 0.5 { return cb * 2 * cs }
        let s = 2 * cs - 1
        return cb + s - cb * s
    }

    /// The non-separable blend function B(backdrop, source) for the hue, saturation, color and luminosity modes.
    static func nonSeparable(
        _ mode: DrawingBlendMode,
        backdrop cb: (Double, Double, Double),
        source cs: (Double, Double, Double)
    ) -> (Double, Double, Double) {
        switch mode {
        case .hue: return setLum(setSat(cs, sat(cb)), lum(cb))
        case .saturation: return setLum(setSat(cb, sat(cs)), lum(cb))
        case .color: return setLum(cs, lum(cb))
        case .luminosity: return setLum(cb, lum(cs))
        default: return cs
        }
    }

    private static func lum(_ c: (Double, Double, Double)) -> Double {
        0.3 * c.0 + 0.59 * c.1 + 0.11 * c.2
    }

    private static func sat(_ c: (Double, Double, Double)) -> Double {
        max(c.0, c.1, c.2) - min(c.0, c.1, c.2)
    }

    private static func setLum(_ c: (Double, Double, Double), _ l: Double) -> (Double, Double, Double) {
        let d = l - lum(c)
        return clipColor((c.0 + d, c.1 + d, c.2 + d))
    }

    private static func clipColor(_ c: (Double, Double, Double)) -> (Double, Double, Double) {
        let l = lum(c)
        let n = min(c.0, c.1, c.2)
        let x = max(c.0, c.1, c.2)
        func adjust(_ v: Double) -> Double {
            var out = v
            if n < 0 { out = l + (out - l) * l / (l - n) }
            if x > 1 { out = l + (out - l) * (1 - l) / (x - l) }
            return out
        }
        return (adjust(c.0), adjust(c.1), adjust(c.2))
    }

    private static func setSat(_ c: (Double, Double, Double), _ s: Double) -> (Double, Double, Double) {
        let values = [c.0, c.1, c.2]
        guard let maxIndex = values.indices.max(by: { values[$0] < values[$1] }),
              let minIndex = values.indices.min(by: { values[$0] < values[$1] }),
              maxIndex != minIndex else {
            return (0, 0, 0)
        }
        let mid = 3 - maxIndex - minIndex
        var out = [0.0, 0.0, 0.0]
        let range = values[maxIndex] - values[minIndex]
        out[mid] = (values[mid] - values[minIndex]) * s / range
        out[maxIndex] = s
        out[minIndex] = 0
        return (out[0], out[1], out[2])
    }
}
