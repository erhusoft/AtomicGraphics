import Foundation
#if canImport(CDirect2D)
import CDirect2D
#endif

public final class D2DNativeRenderTarget: D2DRenderTargetBackend, @unchecked Sendable {
    #if canImport(CDirect2D)
    private var factory: D2DFactoryRef?
    private var renderTarget: D2DRenderTargetRef?
    #endif
    public private(set) var size: CGSize
    public private(set) var isDrawing: Bool = false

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
    /// The ID2D1RenderTarget, for what draws in it by itself.
    public var native: UnsafeMutableRawPointer? { renderTarget }
    #endif

    deinit {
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
        D2DRenderTargetBeginDraw(rt)
        #endif
    }

    public func endDraw() -> Bool {
        #if canImport(CDirect2D)
        guard let rt = renderTarget else { return false }
        isDrawing = false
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
                      let pathGeo = D2DPathGeometryCreate(fact),
                      let sink = D2DPathGeometryOpen(pathGeo) else { continue }

                var isFigureOpen = false
                for element in path.elements {
                    switch element {
                    case .moveToPoint(let pt):
                        if isFigureOpen { D2DGeometrySinkEndFigure(sink, false) }
                        D2DGeometrySinkBeginFigure(sink, D2DPoint(x: pt.x, y: pt.y), true)
                        isFigureOpen = true
                    case .addLineToPoint(let pt):
                        if isFigureOpen { D2DGeometrySinkAddLine(sink, D2DPoint(x: pt.x, y: pt.y)) }
                    case .addQuadCurveToPoint(let control, let pt):
                        if isFigureOpen {
                            let p1 = D2DPoint(x: control.x, y: control.y)
                            let p2 = D2DPoint(x: control.x, y: control.y)
                            let p3 = D2DPoint(x: pt.x, y: pt.y)
                            D2DGeometrySinkAddBezier(sink, p1, p2, p3)
                        }
                    case .addCurveToPoint(let control1, let control2, let pt):
                        if isFigureOpen {
                            let p1 = D2DPoint(x: control1.x, y: control1.y)
                            let p2 = D2DPoint(x: control2.x, y: control2.y)
                            let p3 = D2DPoint(x: pt.x, y: pt.y)
                            D2DGeometrySinkAddBezier(sink, p1, p2, p3)
                        }
                    case .closeSubpath:
                        if isFigureOpen {
                            D2DGeometrySinkEndFigure(sink, true)
                            isFigureOpen = false
                        }
                    }
                }
                if isFigureOpen { D2DGeometrySinkEndFigure(sink, false) }
                D2DGeometrySinkClose(sink)
                D2DGeometrySinkRelease(sink)

                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                D2DRenderTargetFillGeometry(rt, pathGeo, d2dCol)
                D2DGeometryRelease(pathGeo)

            case .strokePath(let path, let color, let strokeWidth, let alpha):
                guard let fact = factory,
                      let pathGeo = D2DPathGeometryCreate(fact),
                      let sink = D2DPathGeometryOpen(pathGeo) else { continue }

                var isFigureOpen = false
                for element in path.elements {
                    switch element {
                    case .moveToPoint(let pt):
                        if isFigureOpen { D2DGeometrySinkEndFigure(sink, false) }
                        D2DGeometrySinkBeginFigure(sink, D2DPoint(x: pt.x, y: pt.y), false)
                        isFigureOpen = true
                    case .addLineToPoint(let pt):
                        if isFigureOpen { D2DGeometrySinkAddLine(sink, D2DPoint(x: pt.x, y: pt.y)) }
                    case .addQuadCurveToPoint(let control, let pt):
                        if isFigureOpen {
                            let p1 = D2DPoint(x: control.x, y: control.y)
                            let p2 = D2DPoint(x: control.x, y: control.y)
                            let p3 = D2DPoint(x: pt.x, y: pt.y)
                            D2DGeometrySinkAddBezier(sink, p1, p2, p3)
                        }
                    case .addCurveToPoint(let control1, let control2, let pt):
                        if isFigureOpen {
                            let p1 = D2DPoint(x: control1.x, y: control1.y)
                            let p2 = D2DPoint(x: control2.x, y: control2.y)
                            let p3 = D2DPoint(x: pt.x, y: pt.y)
                            D2DGeometrySinkAddBezier(sink, p1, p2, p3)
                        }
                    case .closeSubpath:
                        if isFigureOpen {
                            D2DGeometrySinkEndFigure(sink, true)
                            isFigureOpen = false
                        }
                    }
                }
                if isFigureOpen { D2DGeometrySinkEndFigure(sink, false) }
                D2DGeometrySinkClose(sink)
                D2DGeometrySinkRelease(sink)

                var d2dCol = color.d2dColor
                if alpha < 1.0 { d2dCol.a *= alpha }
                D2DRenderTargetDrawGeometry(rt, pathGeo, d2dCol, strokeWidth)
                D2DGeometryRelease(pathGeo)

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
}
