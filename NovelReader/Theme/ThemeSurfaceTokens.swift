import Foundation
import SwiftUI

/// Schema v5 paired Light / Dark token value supporting clean day/night semantic resolution.
struct ThemeDayNightValue<Value: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
    var light: Value
    var dark: Value

    init(light: Value, dark: Value) {
        self.light = light
        self.dark = dark
    }

    init(uniform value: Value) {
        self.light = value
        self.dark = value
    }

    func resolved(isDark: Bool) -> Value {
        isDark ? dark : light
    }
}

/// Unified 4-level semantic surface hierarchy for iOS 27 Liquid Glass rendering:
/// Level 0 Canvas -> Level 1 Glass -> Level 2 Elevated Card -> Level 3 Specular Rim Highlight.
enum ThemeSurfaceLevel: Int, CaseIterable, Codable, Sendable {
    case canvas = 0
    case glass = 1
    case elevatedCard = 2
    case specularRim = 3

    var displayName: String {
        switch self {
        case .canvas: return "画布底层"
        case .glass: return "液态玻璃层"
        case .elevatedCard: return "浮起卡片层"
        case .specularRim: return "顶部高光边"
        }
    }
}

/// Optional Schema v5 semantic surface tokens persisted alongside `ChromeThemeConfig`.
/// Fully backward-compatible with Schema v4 `packs.json` and `.qtheme` archives (omitted fields fall back to v4 chrome values).
struct ThemeSurfaceTokens: Codable, Hashable, Sendable {
    var canvasTint: ThemeDayNightValue<String?>?
    var glassTint: ThemeDayNightValue<String?>?
    var cardSurface: ThemeDayNightValue<String?>?
    var cardBorder: ThemeDayNightValue<String?>?
    /// Enables subtle top-edge optical specular rim highlight on Liquid Glass cards.
    var specularHighlightEnabled: Bool
    /// Normalized intensity (`0.0 ... 1.0`) of the top-edge specular rim sheen.
    var specularRimIntensity: Double

    static let `default` = ThemeSurfaceTokens(
        canvasTint: nil,
        glassTint: nil,
        cardSurface: nil,
        cardBorder: nil,
        specularHighlightEnabled: true,
        specularRimIntensity: 0.28
    )

    init(
        canvasTint: ThemeDayNightValue<String?>? = nil,
        glassTint: ThemeDayNightValue<String?>? = nil,
        cardSurface: ThemeDayNightValue<String?>? = nil,
        cardBorder: ThemeDayNightValue<String?>? = nil,
        specularHighlightEnabled: Bool = true,
        specularRimIntensity: Double = 0.28
    ) {
        self.canvasTint = canvasTint
        self.glassTint = glassTint
        self.cardSurface = cardSurface
        self.cardBorder = cardBorder
        self.specularHighlightEnabled = specularHighlightEnabled
        self.specularRimIntensity = specularRimIntensity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        canvasTint = try c.decodeIfPresent(ThemeDayNightValue<String?>.self, forKey: .canvasTint)
        glassTint = try c.decodeIfPresent(ThemeDayNightValue<String?>.self, forKey: .glassTint)
        cardSurface = try c.decodeIfPresent(ThemeDayNightValue<String?>.self, forKey: .cardSurface)
        cardBorder = try c.decodeIfPresent(ThemeDayNightValue<String?>.self, forKey: .cardBorder)
        specularHighlightEnabled = try c.decodeIfPresent(Bool.self, forKey: .specularHighlightEnabled) ?? true
        specularRimIntensity = try c.decodeIfPresent(Double.self, forKey: .specularRimIntensity) ?? 0.28
    }

    /// Synthesizes unified v5 tokens from either explicit `pack.surfaceTokens` or legacy v4 `pack.chrome` pairs.
    static func resolved(from pack: ThemePack) -> ThemeSurfaceTokens {
        let explicit = pack.surfaceTokens
        let chrome = pack.chrome
        return ThemeSurfaceTokens(
            canvasTint: explicit?.canvasTint ?? ThemeDayNightValue(light: chrome.canvasTintHex, dark: chrome.darkCanvasTintHex),
            glassTint: explicit?.glassTint ?? ThemeDayNightValue(light: chrome.glassTintHex, dark: chrome.darkGlassTintHex),
            cardSurface: explicit?.cardSurface ?? ThemeDayNightValue(light: chrome.cardSurfaceHex, dark: chrome.darkCardSurfaceHex),
            cardBorder: explicit?.cardBorder ?? ThemeDayNightValue(light: chrome.cardBorderHex, dark: chrome.darkCardBorderHex),
            specularHighlightEnabled: explicit?.specularHighlightEnabled ?? true,
            specularRimIntensity: min(max(explicit?.specularRimIntensity ?? 0.28, 0.0), 1.0)
        )
    }
}
