import CoreGraphics
import CoreText
import CryptoKit
import Foundation

/// Pure-Swift font glyph-outline fingerprinter modeled after Legado's `QueryTTF`.
/// Maps Unicode codepoints <-> normalized glyph outline SHA-256 digests using CoreText
/// so obfuscated webfont chapters can be decoded without an embedded JVM.
final class LegadoQueryTTF: @unchecked Sendable {
    private let unicodeToGlyf: [Int: String]
    private let glyfToUnicode: [String: Int]

    var glyphCount: Int { unicodeToGlyf.count }

    init?(data: Data) {
        guard !data.isEmpty,
              let provider = CGDataProvider(data: data as CFData),
              let cgFont = CGFont(provider) else {
            return nil
        }
        let ctFont = CTFontCreateWithGraphicsFont(cgFont, 1000.0, nil, nil)

        var u2g: [Int: String] = [:]
        var g2u: [String: Int] = [:]

        // Probe BMP codepoints in batches via CoreText; only compute CGPath for mapped glyphs.
        let batchSize = 2048
        var chars = [UniChar](repeating: 0, count: batchSize)
        var glyphs = [CGGlyph](repeating: 0, count: batchSize)
        var glyphDigestCache: [CGGlyph: String] = [:]

        var start = 0x0020
        while start <= 0xFFFF {
            let end = min(start + batchSize - 1, 0xFFFF)
            let count = end - start + 1
            for i in 0..<count {
                chars[i] = UniChar(start + i)
                glyphs[i] = 0
            }
            _ = CTFontGetGlyphsForCharacters(ctFont, chars, &glyphs, count)
            for i in 0..<count {
                let glyph = glyphs[i]
                guard glyph != 0 else { continue }
                let codepoint = start + i
                // Skip surrogate range
                if codepoint >= 0xD800 && codepoint <= 0xDFFF { continue }
                let digest: String
                if let cached = glyphDigestCache[glyph] {
                    digest = cached
                } else {
                    guard let computed = Self.fingerprint(glyph: glyph, font: ctFont) else { continue }
                    glyphDigestCache[glyph] = computed
                    digest = computed
                }
                u2g[codepoint] = digest
                if g2u[digest] == nil {
                    g2u[digest] = codepoint
                }
            }
            start = end + 1
        }

        self.unicodeToGlyf = u2g
        self.glyfToUnicode = g2u
    }

    convenience init?(base64: String) {
        var cleaned = base64.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comma = cleaned.firstIndex(of: ","), cleaned.lowercased().hasPrefix("data:") {
            cleaned = String(cleaned[cleaned.index(after: comma)...])
        }
        guard !cleaned.isEmpty,
              let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) else {
            return nil
        }
        self.init(data: data)
    }

    func getGlyf(byUnicode unicode: Int) -> String? {
        unicodeToGlyf[unicode]
    }

    func getGlyf(for character: Character) -> String? {
        guard let scalar = character.unicodeScalars.first else { return nil }
        return unicodeToGlyf[Int(scalar.value)]
    }

    func getUnicode(byGlyf glyf: String) -> Int? {
        glyfToUnicode[glyf]
    }

    func getCharacter(byGlyf glyf: String) -> Character? {
        guard let codepoint = glyfToUnicode[glyf],
              let scalar = UnicodeScalar(codepoint) else {
            return nil
        }
        return Character(scalar)
    }

    /// Translates `text` encoded with this obfuscated font into standard characters using `reference`.
    func translate(_ text: String, usingReference reference: LegadoQueryTTF) -> String {
        Self.decodeObfuscatedText(text, obfuscatedFont: self, referenceFont: reference)
    }

    static func decodeObfuscatedText(
        _ text: String,
        obfuscatedFont: LegadoQueryTTF,
        referenceFont: LegadoQueryTTF
    ) -> String {
        guard !text.isEmpty else { return text }
        var output = String()
        output.reserveCapacity(text.count)
        for ch in text {
            if let digest = obfuscatedFont.getGlyf(for: ch),
               let mapped = referenceFont.getCharacter(byGlyf: digest) {
                output.append(mapped)
            } else {
                output.append(ch)
            }
        }
        return output
    }

    private static func fingerprint(glyph: CGGlyph, font: CTFont) -> String? {
        guard let path = CTFontCreatePathForGlyph(font, glyph, nil) else {
            return nil
        }
        var tokens: [String] = []
        path.applyWithBlock { elementPointer in
            let element = elementPointer.pointee
            switch element.type {
            case .moveToPoint:
                let p = element.points[0]
                tokens.append("M\(Int(p.x.rounded())),\(Int(p.y.rounded()))")
            case .addLineToPoint:
                let p = element.points[0]
                tokens.append("L\(Int(p.x.rounded())),\(Int(p.y.rounded()))")
            case .addQuadCurveToPoint:
                let c = element.points[0]
                let p = element.points[1]
                tokens.append("Q\(Int(c.x.rounded())),\(Int(c.y.rounded())),\(Int(p.x.rounded())),\(Int(p.y.rounded()))")
            case .addCurveToPoint:
                let c1 = element.points[0]
                let c2 = element.points[1]
                let p = element.points[2]
                tokens.append("C\(Int(c1.x.rounded())),\(Int(c1.y.rounded())),\(Int(c2.x.rounded())),\(Int(c2.y.rounded())),\(Int(p.x.rounded())),\(Int(p.y.rounded()))")
            case .closeSubpath:
                tokens.append("Z")
            @unknown default:
                break
            }
        }
        guard !tokens.isEmpty else { return nil }
        let canonical = tokens.joined(separator: ";")
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
