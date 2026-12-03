import SwiftUI

/// Future-proof app skin identifier so additional skins (e.g. Song Ink, E-Ink)
/// can be registered later without rewriting views or business logic.
enum AppSkinKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case tactileBookcraft

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .tactileBookcraft: return "实体书房"
        }
    }
}

/// Semantic visual tokens for the app chrome (Bookshelf, Discover, Settings, HUD).
/// Automatically adapts between warm ivory linen (Light) and dark mahogany study (Dark).
struct AppSkinPalette {
    let canvasTop: Color
    let canvasBottom: Color
    let cardSurface: Color
    let cardElevated: Color
    let cardBorder: Color
    let inkPrimary: Color
    let inkSecondary: Color
    let inkMuted: Color
    let accent: Color
    let primaryButtonBg: Color
    let primaryButtonFg: Color
    let shelfTop: Color
    let shelfBottom: Color
    let shelfShadow: Color

    static func palette(for skin: AppSkinKind = .tactileBookcraft, colorScheme: ColorScheme) -> AppSkinPalette {
        switch skin {
        case .tactileBookcraft:
            if colorScheme == .dark {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.11, green: 0.10, blue: 0.09),
                    canvasBottom: Color(red: 0.08, green: 0.07, blue: 0.065),
                    cardSurface: Color(red: 0.15, green: 0.135, blue: 0.12),
                    cardElevated: Color(red: 0.18, green: 0.16, blue: 0.14),
                    cardBorder: Color(red: 0.85, green: 0.76, blue: 0.64).opacity(0.14),
                    inkPrimary: Color(red: 0.94, green: 0.91, blue: 0.86),
                    inkSecondary: Color(red: 0.72, green: 0.67, blue: 0.60),
                    inkMuted: Color(red: 0.52, green: 0.48, blue: 0.43),
                    accent: Color(red: 0.85, green: 0.44, blue: 0.30),
                    primaryButtonBg: Color(red: 0.88, green: 0.82, blue: 0.72),
                    primaryButtonFg: Color(red: 0.12, green: 0.10, blue: 0.08),
                    shelfTop: Color(red: 0.24, green: 0.19, blue: 0.15),
                    shelfBottom: Color(red: 0.16, green: 0.125, blue: 0.10),
                    shelfShadow: Color.black.opacity(0.45)
                )
            } else {
                return AppSkinPalette(
                    canvasTop: Color(red: 0.97, green: 0.95, blue: 0.905),
                    canvasBottom: Color(red: 0.94, green: 0.91, blue: 0.85),
                    cardSurface: Color(red: 0.995, green: 0.988, blue: 0.968),
                    cardElevated: Color(red: 0.965, green: 0.935, blue: 0.88),
                    cardBorder: Color(red: 0.47, green: 0.38, blue: 0.27).opacity(0.16),
                    inkPrimary: Color(red: 0.18, green: 0.14, blue: 0.10),
                    inkSecondary: Color(red: 0.48, green: 0.41, blue: 0.33),
                    inkMuted: Color(red: 0.62, green: 0.54, blue: 0.45),
                    accent: Color(red: 0.72, green: 0.24, blue: 0.17),
                    primaryButtonBg: Color(red: 0.23, green: 0.175, blue: 0.125),
                    primaryButtonFg: Color(red: 0.98, green: 0.96, blue: 0.92),
                    shelfTop: Color(red: 0.87, green: 0.805, blue: 0.71),
                    shelfBottom: Color(red: 0.77, green: 0.69, blue: 0.575),
                    shelfShadow: Color(red: 0.28, green: 0.20, blue: 0.11).opacity(0.20)
                )
            }
        }
    }

    var canvasGradient: LinearGradient {
        LinearGradient(colors: [canvasTop, canvasBottom], startPoint: .top, endPoint: .bottom)
    }

    var shelfGradient: LinearGradient {
        LinearGradient(colors: [shelfTop, shelfBottom], startPoint: .top, endPoint: .bottom)
    }
}

extension Font {
    /// Chinese-friendly Songti serif display font for Bookcraft headings.
    static func bookSerif(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        let uiName = (weight == .bold || weight == .semibold || weight == .heavy)
            ? "STSongti-SC-Bold"
            : "STSongti-SC-Regular"
        if UIFont(name: uiName, size: size) != nil {
            return .custom(uiName, size: size)
        }
        return .system(size: size, weight: weight, design: .serif)
    }
}
