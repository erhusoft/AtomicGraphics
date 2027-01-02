import Foundation

public final class D2DVirtualRenderTarget: D2DRenderTargetBackend, @unchecked Sendable {
    public private(set) var size: CGSize
    public private(set) var isDrawing: Bool = false
    public private(set) var executedCommandCount: Int = 0
    public private(set) var lastClearColor: CGColor?

    public init(size: CGSize) {
        self.size = size
    }

    public func beginDraw() {
        isDrawing = true
        executedCommandCount = 0
    }

    public func endDraw() -> Bool {
        isDrawing = false
        return true
    }

    public func clear(color: CGColor) {
        lastClearColor = color
    }

    public func resize(size: CGSize) {
        self.size = size
    }

    public func execute(commands: [CGContext.DrawingCommand]) {
        guard isDrawing else { return }
        executedCommandCount += commands.count
    }

    public func drawGlyphRun(_ run: CGContext.GlyphRunCommand) {
        guard isDrawing else { return }
        executedCommandCount += 1
    }

    public func executeCommands() {
        guard isDrawing else { return }
        executedCommandCount += 1
    }

    public func pushClip(rect: CGRect) {
        guard isDrawing else { return }
        executedCommandCount += 1
    }

    public func popClip() {
        guard isDrawing else { return }
        executedCommandCount += 1
    }

    public func fillLinearGradient(rect: CGRect, startPoint: CGPoint, endPoint: CGPoint, startColor: CGColor, endColor: CGColor) {
        guard isDrawing else { return }
        executedCommandCount += 1
    }
}
