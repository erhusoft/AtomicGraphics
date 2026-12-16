import Foundation

public protocol D2DRenderTargetBackend: AnyObject, Sendable {
    func beginDraw()
    func endDraw() -> Bool
    func clear(color: CGColor)
    func resize(size: CGSize)
    func execute(commands: [CGContext.DrawingCommand])
    func executeCommands()
    func pushClip(rect: CGRect)
    func popClip()
    func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor)
}

extension D2DRenderTargetBackend {
    public func executeCommands() {}
    public func pushClip(rect: CGRect) {}
    public func popClip() {}
    public func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor) {}
}
