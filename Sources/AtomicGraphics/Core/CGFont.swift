import Foundation
#if canImport(CDirect2D)
import CDirect2D
#endif

/// The index of a glyph inside a font (`CoreGraphics.CGGlyph`).
public typealias CGGlyph = UInt16

/// A font face used for glyph drawing in `CGContext` (`CoreGraphics.CGFont`).
///
/// On Windows, wraps a retained `IDWriteFontFace*` so `CGContext.showGlyphs(_:at:)` can submit
/// glyph runs directly to `ID2D1RenderTarget::DrawGlyphRun` without tessellating outlines on the CPU.
public final class CGFont: Equatable, Hashable, @unchecked Sendable {
    /// Underlying native font face pointer (`IDWriteFontFace*` on Windows, or `nil` when headless/portable).
    public let nativeFace: UnsafeMutableRawPointer?
    /// Optional family or PostScript name for identification and equality when `nativeFace` is `nil`.
    public let fullName: String?

    /// Wraps an existing native font face (`IDWriteFontFace*` on Windows), retaining it for the lifetime of this object.
    public init(nativeFace: UnsafeMutableRawPointer?, fullName: String? = nil) {
        self.nativeFace = nativeFace
        self.fullName = fullName
        #if canImport(CDirect2D)
        if let nativeFace {
            D2DFontFaceRetain(nativeFace)
        }
        #endif
    }

    /// Resolves a system font face by family name (`CoreGraphics.CGFont(_:)`).
    public init?(_ fontName: String) {
        guard !fontName.isEmpty else { return nil }
        self.fullName = fontName
        #if os(Windows) && canImport(CDirect2D)
        let face: UnsafeMutableRawPointer? = fontName.withCString(encodedAs: UTF16.self) { ptr in
            D2DFontFaceCreateByName(ptr)
        }
        guard let face else { return nil }
        self.nativeFace = face
        #else
        self.nativeFace = nil
        #endif
    }

    deinit {
        #if canImport(CDirect2D)
        if let nativeFace {
            D2DFontFaceRelease(nativeFace)
        }
        #endif
    }

    /// Returns the glyph index for a Unicode scalar value in this font face (0 when unavailable).
    public func glyph(for unicodeScalar: UnicodeScalar) -> CGGlyph {
        #if canImport(CDirect2D)
        guard let nativeFace else { return 0 }
        return D2DFontFaceGetGlyphIndex(nativeFace, unicodeScalar.value)
        #else
        return 0
        #endif
    }

    public static func == (lhs: CGFont, rhs: CGFont) -> Bool {
        if lhs === rhs { return true }
        if lhs.nativeFace != nil || rhs.nativeFace != nil {
            return lhs.nativeFace == rhs.nativeFace
        }
        return lhs.fullName == rhs.fullName
    }

    public func hash(into hasher: inout Hasher) {
        if let nativeFace {
            hasher.combine(UInt(bitPattern: nativeFace))
        } else {
            hasher.combine(fullName)
        }
    }
}
