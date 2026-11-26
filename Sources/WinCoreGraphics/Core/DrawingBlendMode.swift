/// How a blend layer is composited over what is beneath it. The cases follow the W3C compositing and blending spec,
/// plus the Porter-Duff and additive modes SwiftUI exposes.
public enum DrawingBlendMode: Sendable, Equatable, CaseIterable {
    case normal
    case multiply
    case screen
    case overlay
    case darken
    case lighten
    case colorDodge
    case colorBurn
    case softLight
    case hardLight
    case difference
    case exclusion
    case hue
    case saturation
    case color
    case luminosity
    case sourceAtop
    case destinationOver
    case destinationOut
    case plusDarker
    case plusLighter
}
