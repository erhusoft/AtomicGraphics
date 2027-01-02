import Foundation
#if canImport(CDirect2D)
import CDirect2D
#endif

public final class D2DNativeRenderTarget: D2DRenderTargetBackend, @unchecked Sendable {
    #if canImport(CDirect2D)
    private var factory: D2DFactoryRef?
    private var renderTarget: D2DRenderTargetRef?
    #endif
    #if os(Windows)
    /// The bitmap of a see-through window, when it draws in one: `renderTarget` is then its own.
    private var layered: D2DLayeredTargetRef?
    #endif
    public private(set) var size: CGSize
    public private(set) var isDrawing: Bool = false
    private var antialiasState: CGContext.AntialiasState = .default

    public init?(hwnd: UnsafeMutableRawPointer, size: CGSize) {
        self.size = size
        #if canImport(CDirect2D)
        guard let fact = D2DFactoryCreate() else { return nil }
        self.factory = fact

        let d2dSize = D2DSize(width: size.width, height: size.height)
        guard let rt = D2DRenderTargetCreateHwnd(fact, hwnd, d2dSize) else {
            return nil
        }
        self.renderTarget = rt
        #endif
    }

    #if os(Windows)
    /// Draws in `hwnd`, a window with `WS_EX_LAYERED`: what is not drawn is see-through, and the pointer goes through it
    /// to what is behind. Each frame is put on the screen when it ends.
    public init?(layeredWindow hwnd: UnsafeMutableRawPointer, size: CGSize) {
        self.size = size
        guard let fact = D2DFactoryCreate() else { return nil }
        self.factory = fact
        guard let target = D2DLayeredTargetCreate(fact, hwnd, D2DSize(width: size.width, height: size.height)) else { return nil }
        self.layered = target
        self.renderTarget = D2DLayeredTargetRenderTarget(target)
    }

    /// Whether it draws in a see-through window.
    public var isLayered: Bool { layered != nil }

    /// Creates a software/WIC offscreen Direct2D render target for pixel readback and tests.
    public init?(offscreenSize size: CGSize) {
        self.size = size
        guard let fact = D2DFactoryCreate() else { return nil }
        self.factory = fact
        guard let rt = D2DRenderTargetCreateWicOffscreen(Int32(max(1, Int(size.width.rounded()))), Int32(max(1, Int(size.height.rounded())))) else {
            return nil
        }
        self.renderTarget = rt
    }

    /// Reads premultiplied BGRA8 pixels from an offscreen render target created with `init?(offscreenSize:)`.
    public func readOffscreenBGRA() -> [UInt8]? {
        guard let rt = renderTarget else { return nil }
        let w = max(1, Int(size.width.rounded()))
        let h = max(1, Int(size.height.rounded()))
        let rowBytes = UInt32(w * 4)
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok = bytes.withUnsafeMutableBufferPointer { buf in
            D2DRenderTargetReadWicPixels(rt, buf.baseAddress, rowBytes)
        }
        return ok ? bytes : nil
    }

    /// The ID2D1RenderTarget, for what draws in it by itself.
    public var native: UnsafeMutableRawPointer? { renderTarget }

    /// Fills a bubble in a see-through window: a rounded rectangle and, if there is `arrow`, a triangle from its side to the
    /// tip, as one shape with one edge, over a soft shadow.
    public func fillBubble(_ body: CGRect, cornerRadius: Double, arrow: (base1: CGPoint, tip: CGPoint, base2: CGPoint)?,
                           fill: CGColor, border: CGColor, borderWidth: Double, shadow: CGColor, shadowRadius: Double, shadowOffset: Double) {
        guard let layered, isDrawing else { return }
        let point = { (p: CGPoint) in D2DPoint(x: p.x, y: p.y) }
        let none = CGPoint(x: 0, y: 0)
        D2DLayeredTargetFillBubble(layered, D2DRect(x: body.origin.x, y: body.origin.y, width: body.size.width, height: body.size.height),
                                   cornerRadius, arrow != nil, point(arrow?.base1 ?? none), point(arrow?.tip ?? none),
                                   point(arrow?.base2 ?? none), fill.d2dColor, border.d2dColor, borderWidth, shadow.d2dColor,
                                   shadowRadius, shadowOffset)
    }
    #endif

    deinit {
        #if os(Windows)
        if let layered {
            D2DLayeredTargetRelease(layered)
            renderTarget = nil
        }
        #endif
        #if canImport(CDirect2D)
        if let rt = renderTarget {
            D2DRenderTargetRelease(rt)
        }
        if let fact = factory {
            D2DFactoryRelease(fact)
        }
        #endif
    }

    public func beginDraw() {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        isDrawing = true
        #if os(Windows)
        if let layered { return D2DLayeredTargetBeginDraw(layered) }
        #endif
        D2DRenderTargetBeginDraw(rt)
        #endif
    }

    public func endDraw() -> Bool {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return false }
        isDrawing = false
        #if os(Windows)
        if let layered { return D2DLayeredTargetEndDraw(layered) == 0 }
        #endif
        let hr = D2DRenderTargetEndDraw(rt)
        return hr == 0
        #else
        return true
        #endif
    }

    public func clear(color: CGColor) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        D2DRenderTargetClear(rt, color.d2dColor)
        #endif
    }

    public func resize(size: CGSize) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        self.size = size
        let d2dSize = D2DSize(width: size.width, height: size.height)
        #if os(Windows)
        if let layered {
            _ = D2DLayeredTargetResize(layered, d2dSize)
            return
        }
        #endif
        _ = D2DRenderTargetResize(rt, d2dSize)
        #endif
    }

    public func fillRectangle(_ rect: CGRect, color: CGColor) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        D2DRenderTargetFillRectangle(rt, d2dRect, color.d2dColor)
        #endif
    }

    public func drawRectangle(_ rect: CGRect, color: CGColor, strokeWidth: Double) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        D2DRenderTargetDrawRectangle(rt, d2dRect, color.d2dColor, strokeWidth)
        #endif
    }

    public func fillRoundedRectangle(_ rect: CGRect, cornerRadius: Double, color: CGColor) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        let d2dRounded = D2DRoundedRect(rect: d2dRect, radiusX: cornerRadius, radiusY: cornerRadius)
        D2DRenderTargetFillRoundedRectangle(rt, d2dRounded, color.d2dColor)
        #endif
    }

    public func drawRoundedRectangle(_ rect: CGRect, cornerRadius: Double, color: CGColor, strokeWidth: Double) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        let d2dRounded = D2DRoundedRect(rect: d2dRect, radiusX: cornerRadius, radiusY: cornerRadius)
        D2DRenderTargetDrawRoundedRectangle(rt, d2dRounded, color.d2dColor, strokeWidth)
        #endif
    }

    public func fillEllipse(in rect: CGRect, color: CGColor) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        let center = D2DPoint(x: rect.origin.x + rect.size.width / 2.0, y: rect.origin.y + rect.size.height / 2.0)
        let d2dEllipse = D2DEllipse(point: center, radiusX: rect.size.width / 2.0, radiusY: rect.size.height / 2.0)
        D2DRenderTargetFillEllipse(rt, d2dEllipse, color.d2dColor)
        #endif
    }

    public func drawEllipse(in rect: CGRect, color: CGColor, strokeWidth: Double) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        let center = D2DPoint(x: rect.origin.x + rect.size.width / 2.0, y: rect.origin.y + rect.size.height / 2.0)
        let d2dEllipse = D2DEllipse(point: center, radiusX: rect.size.width / 2.0, radiusY: rect.size.height / 2.0)
        D2DRenderTargetDrawEllipse(rt, d2dEllipse, color.d2dColor, strokeWidth)
        #endif
    }

    public func pushClip(rect: CGRect) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        D2DRenderTargetPushAxisAlignedClip(rt, d2dRect)
        #endif
    }

    public func popClip() {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        D2DRenderTargetPopAxisAlignedClip(rt)
        #endif
    }

    #if canImport(CDirect2D)
    /// The drawing state each translation saved, the latest last. A translation that saved none keeps its place, so
    /// that each one is given back in its turn.
    private var savedStates: [UnsafeMutableRawPointer?] = []
    /// The layer of each group of opacity, the latest last, with its place kept the same way.
    private var opacityLayers: [UnsafeMutableRawPointer?] = []
    #endif

    public func pushTranslation(dx: Double, dy: Double) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        savedStates.append(D2DRenderTargetPushTranslation(rt, dx, dy))
        #endif
    }

    public func popTranslation() {
        #if canImport(CDirect2D)
        guard let rt = renderTarget, let state = savedStates.popLast() else { return }
        D2DRenderTargetPopTranslation(rt, state)
        #endif
    }

    public func pushOpacity(_ opacity: Double) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        opacityLayers.append(D2DRenderTargetPushOpacity(rt, opacity))
        #endif
    }

    public func popOpacity() {
        #if canImport(CDirect2D)
        guard let rt = renderTarget, let layer = opacityLayers.popLast() else { return }
        D2DRenderTargetPopOpacity(rt, layer)
        #endif
    }

    public func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
        let sPt = D2DPoint(x: startPoint.x, y: startPoint.y)
        let ePt = D2DPoint(x: endPoint.x, y: endPoint.y)
        D2DRenderTargetFillLinearGradient(rt, d2dRect, sPt, ePt, startColor.d2dColor, endColor.d2dColor)
        #endif
    }

    public func executeCommands() {}

    public func setAntialiasState(_ state: CGContext.AntialiasState) {
        antialiasState = state
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return }
        D2DRenderTargetSetAntialiasMode(rt, state.antialiasing)
        let textMode: Int32
        if !state.antialiasing {
            textMode = 0 // D2D1_TEXT_ANTIALIAS_MODE_ALIASED
        } else if !state.fontSmoothing {
            textMode = 1 // D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE
        } else {
            textMode = 2 // D2D1_TEXT_ANTIALIAS_MODE_DEFAULT
        }
        D2DRenderTargetSetTextAntialiasMode(rt, textMode)
        #endif
    }

    public func drawImage(_ command: CGContext.ImageDrawCommand) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget, isDrawing,
              command.pixelWidth > 0, command.pixelHeight > 0,
              command.rgba.count >= command.pixelWidth * command.pixelHeight * 4 else { return }
        let d2dRect = D2DRect(
            x: command.rect.origin.x,
            y: command.rect.origin.y,
            width: command.rect.size.width,
            height: command.rect.size.height
        )
        let m = command.transform
        let matrix6: [Double] = [m.a, m.b, m.c, m.d, m.tx, m.ty]
        let nearest = command.interpolationQuality == .none
        command.rgba.withUnsafeBufferPointer { rgbaBuf in
            matrix6.withUnsafeBufferPointer { matBuf in
                D2DRenderTargetDrawBitmap(
                    rt,
                    rgbaBuf.baseAddress,
                    UInt32(command.pixelWidth),
                    UInt32(command.pixelHeight),
                    d2dRect,
                    matBuf.baseAddress,
                    command.alpha,
                    nearest
                )
            }
        }
        #endif
    }

    public func drawGlyphRun(_ run: CGContext.GlyphRunCommand) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget, isDrawing,
              let face = run.font.nativeFace,
              !run.glyphs.isEmpty, run.glyphs.count == run.positions.count else { return }
        var d2dCol = run.color.d2dColor
        if run.alpha < 1.0 { d2dCol.a *= run.alpha }
        let d2dPositions = run.positions.map { D2DPoint(x: $0.x, y: $0.y) }
        let m = run.transform
        let matrix6: [Double] = [m.a, m.b, m.c, m.d, m.tx, m.ty]
        let measuringMode: Int32 = antialiasState.fontSubpixelPositioning ? 0 : 1
        run.glyphs.withUnsafeBufferPointer { glyphBuf in
            d2dPositions.withUnsafeBufferPointer { posBuf in
                matrix6.withUnsafeBufferPointer { matBuf in
                    D2DRenderTargetDrawGlyphRunWithMode(
                        rt,
                        face,
                        Float(run.fontSize),
                        glyphBuf.baseAddress,
                        posBuf.baseAddress,
                        UInt32(run.glyphs.count),
                        matBuf.baseAddress,
                        d2dCol,
                        measuringMode
                    )
                }
            }
        }
        #endif
    }

    public func execute(commands: [CGContext.DrawingCommand]) {
        #if canImport(CDirect2D)
        guard let rt = renderTarget, isDrawing else { return }
        for command in commands {
            switch command {
            case .fillRect(let rect, let color, let alpha):
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
                D2DRenderTargetFillRectangle(rt, d2dRect, d2dCol)

            case .strokeRect(let rect, let color, let strokeWidth, let alpha):
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
                D2DRenderTargetDrawRectangle(rt, d2dRect, d2dCol, strokeWidth)

            case .fillRoundedRect(let rect, let rx, let ry, let color, let alpha):
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
                let d2dRounded = D2DRoundedRect(rect: d2dRect, radiusX: rx, radiusY: ry)
                D2DRenderTargetFillRoundedRectangle(rt, d2dRounded, d2dCol)

            case .pushClip, .pushClipPolygons, .popClip:
                // Clip commands are not sent to Direct2D yet. Unverified on Windows.
                break

            case .fillLinearGradient, .fillRadialGradient, .strokeLinearGradient, .strokeRadialGradient,
                 .fillAngularGradient, .fillEllipticalGradient, .strokeAngularGradient, .strokeEllipticalGradient:
                // Not drawn on Direct2D yet: it needs an ID2D1LinearGradientBrush wrapper in CDirect2D. Unverified on Windows.
                break

            case .beginBlendLayer, .endBlendLayer:
                // Blend layers are not sent to Direct2D yet (it needs D2D1_BLEND_MODE with layers). Unverified on Windows.
                break

            case .beginBlur, .endBlur:
                // Blur layers are not sent to Direct2D yet (it needs an ID2D1Effect such as Gaussian blur). Unverified on Windows.
                break

            case .fillEllipse(let rect, let color, let alpha):
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                let center = D2DPoint(x: rect.origin.x + rect.size.width / 2.0, y: rect.origin.y + rect.size.height / 2.0)
                let d2dEllipse = D2DEllipse(point: center, radiusX: rect.size.width / 2.0, radiusY: rect.size.height / 2.0)
                D2DRenderTargetFillEllipse(rt, d2dEllipse, d2dCol)

            case .strokeEllipse(let rect, let color, let strokeWidth, let alpha):
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                let center = D2DPoint(x: rect.origin.x + rect.size.width / 2.0, y: rect.origin.y + rect.size.height / 2.0)
                let d2dEllipse = D2DEllipse(point: center, radiusX: rect.size.width / 2.0, radiusY: rect.size.height / 2.0)
                D2DRenderTargetDrawEllipse(rt, d2dEllipse, d2dCol, strokeWidth)

            case .fillPath(let path, let color, let alpha):
                guard let fact = factory,
                      let pathGeo = Self.buildPathGeometry(factory: fact, path: path, filled: true, evenOdd: path.fillRule == .evenOdd) else { continue }
                defer { D2DGeometryRelease(pathGeo) }
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                D2DRenderTargetFillGeometry(rt, pathGeo, d2dCol)

            case .strokePath(let path, let color, let strokeWidth, let alpha):
                guard let fact = factory,
                      let pathGeo = Self.buildPathGeometry(factory: fact, path: path, filled: false, evenOdd: false) else { continue }
                defer { D2DGeometryRelease(pathGeo) }
                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                D2DRenderTargetDrawGeometry(rt, pathGeo, d2dCol, strokeWidth)

            case .drawText(let text, let rect, let fontName, let fontSize, let color):
                let d2dRect = D2DRect(x: rect.origin.x, y: rect.origin.y, width: rect.size.width, height: rect.size.height)
                let d2dColor = color.d2dColor
                #if os(Windows)
                text.withCString(encodedAs: UTF16.self) { textPtr in
                    fontName.withCString(encodedAs: UTF16.self) { fontPtr in
                        D2DRenderTargetDrawText(
                            rt,
                            textPtr,
                            UInt32(text.utf16.count),
                            fontPtr,
                            Float(fontSize),
                            d2dRect,
                            d2dColor
                        )
                    }
                }
                #endif
            }
        }
        #endif
    }

    #if canImport(CDirect2D)
    /// Builds a Direct2D path geometry with the requested fill rule and exact degree-elevated quadratic curves.
    internal static func buildPathGeometry(
        factory: D2DFactoryRef,
        path: CGPath,
        filled: Bool,
        evenOdd: Bool
    ) -> D2DPathGeometryRef? {
        guard let pathGeo = D2DPathGeometryCreate(factory) else { return nil }
        guard let sink = D2DPathGeometryOpen(pathGeo) else {
            D2DGeometryRelease(pathGeo)
            return nil
        }
        defer { D2DGeometrySinkRelease(sink) }

        if filled {
            D2DGeometrySinkSetFillMode(sink, evenOdd)
        }

        var isFigureOpen = false
        var currentPoint = CGPoint.zero
        var figureStart = CGPoint.zero
        for element in path.elements {
            switch element {
            case .moveToPoint(let pt):
                if isFigureOpen { D2DGeometrySinkEndFigure(sink, false) }
                D2DGeometrySinkBeginFigure(sink, D2DPoint(x: pt.x, y: pt.y), filled)
                isFigureOpen = true
                currentPoint = pt
                figureStart = pt
            case .addLineToPoint(let pt):
                if isFigureOpen {
                    D2DGeometrySinkAddLine(sink, D2DPoint(x: pt.x, y: pt.y))
                    currentPoint = pt
                }
            case .addQuadCurveToPoint(let control, let pt):
                if isFigureOpen {
                    let c1 = D2DPoint(
                        x: currentPoint.x + (control.x - currentPoint.x) * (2.0 / 3.0),
                        y: currentPoint.y + (control.y - currentPoint.y) * (2.0 / 3.0)
                    )
                    let c2 = D2DPoint(
                        x: pt.x + (control.x - pt.x) * (2.0 / 3.0),
                        y: pt.y + (control.y - pt.y) * (2.0 / 3.0)
                    )
                    D2DGeometrySinkAddBezier(sink, c1, c2, D2DPoint(x: pt.x, y: pt.y))
                    currentPoint = pt
                }
            case .addCurveToPoint(let control1, let control2, let pt):
                if isFigureOpen {
                    let p1 = D2DPoint(x: control1.x, y: control1.y)
                    let p2 = D2DPoint(x: control2.x, y: control2.y)
                    let p3 = D2DPoint(x: pt.x, y: pt.y)
                    D2DGeometrySinkAddBezier(sink, p1, p2, p3)
                    currentPoint = pt
                }
            case .closeSubpath:
                if isFigureOpen {
                    D2DGeometrySinkEndFigure(sink, true)
                    isFigureOpen = false
                    currentPoint = figureStart
                }
            }
        }
        if isFigureOpen { D2DGeometrySinkEndFigure(sink, false) }
        D2DGeometrySinkClose(sink)
        return pathGeo
    }
    #endif
}
