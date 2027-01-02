import Foundation

public protocol D2DRenderTargetBackend: AnyObject, Sendable {
    func beginDraw()
    func endDraw() -> Bool
    func clear(color: CGColor)
    func resize(size: CGSize)
    func execute(commands: [CGContext.DrawingCommand])
    func drawGlyphRun(_ run: CGContext.GlyphRunCommand)
    func drawImage(_ command: CGContext.ImageDrawCommand)
    func setAntialiasState(_ state: CGContext.AntialiasState)
    func executeCommands()
    func pushClip(rect: CGRect)
    func popClip()
    func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor)
    /// Moves what is drawn from now on by (`dx`, `dy`), on top of wherever it is moved already, until `popTranslation()`.
    func pushTranslation(dx: Double, dy: Double)
    func popTranslation()
    /// Draws what comes next as one group with `opacity` over what is there, until `popOpacity()`.
    func pushOpacity(_ opacity: Double)
    func popOpacity()
}

extension D2DRenderTargetBackend {
    public func drawGlyphRun(_ run: CGContext.GlyphRunCommand) {}
    public func drawImage(_ command: CGContext.ImageDrawCommand) {}
    public func setAntialiasState(_ state: CGContext.AntialiasState) {}
    public func executeCommands() {}
    public func pushClip(rect: CGRect) {}
    public func popClip() {}
    public func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor) {}
    public func pushTranslation(dx: Double, dy: Double) {}
    public func popTranslation() {}
    public func pushOpacity(_ opacity: Double) {}
    public func popOpacity() {}
}
