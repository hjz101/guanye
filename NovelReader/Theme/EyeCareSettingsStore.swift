import Observation
import SwiftUI
import UIKit

enum EyeCareScope: String, CaseIterable, Identifiable, Sendable {
    case global
    case readerOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .global: return "全应用生效"
        case .readerOnly: return "仅阅读正文"
        }
    }
}

enum EyeCareDisplaySurface: Sendable {
    case global
    case reader
}

enum EyeCarePreset: String, CaseIterable, Identifiable, Sendable {
    case warmReading
    case nightAmber
    case coolPaper
    case eInkClassic
    case eInkWarm

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .warmReading: return "暖光护眼"
        case .nightAmber: return "深夜防蓝光"
        case .coolPaper: return "清冷白纸"
        case .eInkClassic: return "经典墨水屏"
        case .eInkWarm: return "暖光墨水屏"
        }
    }

    var systemImage: String {
        switch self {
        case .warmReading: return "sun.haze.fill"
        case .nightAmber: return "moon.stars.fill"
        case .coolPaper: return "snowflake"
        case .eInkClassic: return "book.pages.fill"
        case .eInkWarm: return "sparkles.rectangle.stack"
        }
    }
}

/// Persisted global Eye Care & E-Ink display settings store.
/// Drives real-time color-temperature optical filtering, monochrome E-Ink contrast,
/// high-contrast matte e-paper overrides, and automatic E-Ink flash page transitions.
@Observable
@MainActor
final class EyeCareSettingsStore {
    static let shared = EyeCareSettingsStore()

    private enum Keys {
        static let isEnabled = "eyecare.isEnabled"
        static let scope = "eyecare.scope"
        static let colorTemperature = "eyecare.colorTemperature"
        static let tintIntensity = "eyecare.tintIntensity"
        static let eInkEnabled = "eyecare.eInkEnabled"
        static let eInkContrast = "eyecare.eInkContrast"
        static let eInkHighContrastPaper = "eyecare.eInkHighContrastPaper"
        static let eInkAutoFlashTransition = "eyecare.eInkAutoFlashTransition"
    }

    static let eInkLightPaperHex = "#F3F2EE"
    static let eInkLightInkHex = "#111111"
    static let eInkDarkPaperHex = "#121212"
    static let eInkDarkInkHex = "#EAEAEA"

    private let defaults: UserDefaults

    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    var scope: EyeCareScope {
        didSet { defaults.set(scope.rawValue, forKey: Keys.scope) }
    }

    /// `-1.0` = cool crisp white (`7800K`), `0.0` = neutral (`6500K`), `+1.0` = warm amber (`2700K`).
    var colorTemperature: Double {
        didSet {
            let clamped = min(max(colorTemperature, -1.0), 1.0)
            if clamped != colorTemperature { colorTemperature = clamped; return }
            defaults.set(clamped, forKey: Keys.colorTemperature)
        }
    }

    /// Optical color-temperature filter strength (`0.0...0.45`).
    var tintIntensity: Double {
        didSet {
            let clamped = min(max(tintIntensity, 0.0), 0.45)
            if clamped != tintIntensity { tintIntensity = clamped; return }
            defaults.set(clamped, forKey: Keys.tintIntensity)
        }
    }

    /// Enables E-Ink monochrome mode; turning this on automatically activates Eye Care mode.
    var eInkEnabled: Bool {
        didSet {
            defaults.set(eInkEnabled, forKey: Keys.eInkEnabled)
            if eInkEnabled && !isEnabled {
                isEnabled = true
            }
        }
    }

    /// Contrast multiplier applied while E-Ink mode is active (`1.0...1.30`).
    var eInkContrast: Double {
        didSet {
            let clamped = min(max(eInkContrast, 1.0), 1.30)
            if clamped != eInkContrast { eInkContrast = clamped; return }
            defaults.set(clamped, forKey: Keys.eInkContrast)
        }
    }

    /// Uses pure matte e-paper background & carbon ink in the reader while E-Ink is active.
    var eInkHighContrastPaper: Bool {
        didSet { defaults.set(eInkHighContrastPaper, forKey: Keys.eInkHighContrastPaper) }
    }

    /// Automatically switches reader page turns to `PageTurnMode.eInkFlash` while E-Ink is active.
    var eInkAutoFlashTransition: Bool {
        didSet { defaults.set(eInkAutoFlashTransition, forKey: Keys.eInkAutoFlashTransition) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.bool(forKey: Keys.isEnabled)
        self.scope = EyeCareScope(rawValue: defaults.string(forKey: Keys.scope) ?? "") ?? .global
        let rawTemp = defaults.object(forKey: Keys.colorTemperature) as? Double ?? 0.35
        self.colorTemperature = min(max(rawTemp, -1.0), 1.0)
        let rawIntensity = defaults.object(forKey: Keys.tintIntensity) as? Double ?? 0.22
        self.tintIntensity = min(max(rawIntensity, 0.0), 0.45)
        self.eInkEnabled = defaults.bool(forKey: Keys.eInkEnabled)
        let rawContrast = defaults.object(forKey: Keys.eInkContrast) as? Double ?? 1.12
        self.eInkContrast = min(max(rawContrast, 1.0), 1.30)
        self.eInkHighContrastPaper = defaults.object(forKey: Keys.eInkHighContrastPaper) as? Bool ?? true
        self.eInkAutoFlashTransition = defaults.object(forKey: Keys.eInkAutoFlashTransition) as? Bool ?? true
    }

    // MARK: - Derived Readouts & Visual Resolution

    /// Approximate correlated color temperature in Kelvin (`2700K` warm amber ... `6500K` neutral ... `7800K` cool white).
    var resolvedKelvin: Int {
        if colorTemperature >= 0 {
            return Int((6500.0 - colorTemperature * 3800.0).rounded())
        } else {
            return Int((6500.0 + (-colorTemperature) * 1300.0).rounded())
        }
    }

    var temperatureToneLabel: String {
        if colorTemperature > 0.55 { return "深暖防蓝光" }
        if colorTemperature > 0.08 { return "柔和暖光" }
        if colorTemperature < -0.55 { return "清透冷白" }
        if colorTemperature < -0.08 { return "微冷舒爽" }
        return "自然中性"
    }

    var statusBadgeText: String {
        guard isEnabled else { return "未开启" }
        if eInkEnabled {
            return abs(colorTemperature) > 0.08 && tintIntensity >= 0.02
                ? "墨水屏 · \(resolvedKelvin)K"
                : "墨水屏"
        }
        if abs(colorTemperature) > 0.08 && tintIntensity >= 0.02 {
            return "\(colorTemperature > 0 ? "暖光" : "冷白") \(resolvedKelvin)K"
        }
        return "已开启"
    }

    func isActive(for surface: EyeCareDisplaySurface) -> Bool {
        guard isEnabled else { return false }
        switch surface {
        case .global:
            return scope == .global
        case .reader:
            return true
        }
    }

    /// Computes optical tint overlay color & opacity for the active color temperature.
    /// Light mode uses `.multiply` so black ink stays crisp while bright paper shifts warmly/coolly;
    /// Dark mode uses soft normal alpha at reduced strength so text contrast never crushes.
    func resolvedTintOverlay(isDark: Bool) -> (color: Color, opacity: Double, usesMultiply: Bool)? {
        guard isEnabled, abs(colorTemperature) >= 0.02, tintIntensity >= 0.01 else { return nil }
        let magnitude = min(abs(colorTemperature), 1.0)

        if colorTemperature > 0 {
            // Warm amber shift: deeper amber as temperature moves toward +1.0
            let g = 0.78 - magnitude * 0.22
            let b = 0.34 - magnitude * 0.26
            let baseAlpha = magnitude * tintIntensity
            let effectiveOpacity = isDark ? baseAlpha * 0.45 : baseAlpha
            return (Color(red: 1.0, green: g, blue: b), effectiveOpacity, !isDark)
        } else {
            // Cool sky-white shift: gently softer strength so cool tint remains crisp and airy
            let r = 0.72 - magnitude * 0.14
            let g = 0.88 - magnitude * 0.06
            let baseAlpha = magnitude * tintIntensity * 0.75
            let effectiveOpacity = isDark ? baseAlpha * 0.40 : baseAlpha
            return (Color(red: r, green: g, blue: 1.0), effectiveOpacity, !isDark)
        }
    }

    // MARK: - Presets & Reset

    func applyPreset(_ preset: EyeCarePreset) {
        isEnabled = true
        switch preset {
        case .warmReading:
            eInkEnabled = false
            colorTemperature = 0.42
            tintIntensity = 0.24
        case .nightAmber:
            eInkEnabled = false
            colorTemperature = 0.82
            tintIntensity = 0.34
        case .coolPaper:
            eInkEnabled = false
            colorTemperature = -0.45
            tintIntensity = 0.18
        case .eInkClassic:
            eInkEnabled = true
            eInkContrast = 1.14
            eInkHighContrastPaper = true
            eInkAutoFlashTransition = true
            colorTemperature = 0.0
            tintIntensity = 0.18
        case .eInkWarm:
            eInkEnabled = true
            eInkContrast = 1.12
            eInkHighContrastPaper = true
            eInkAutoFlashTransition = true
            colorTemperature = 0.45
            tintIntensity = 0.22
        }
    }

    func resetToDefault() {
        isEnabled = false
        scope = .global
        colorTemperature = 0.35
        tintIntensity = 0.22
        eInkEnabled = false
        eInkContrast = 1.12
        eInkHighContrastPaper = true
        eInkAutoFlashTransition = true
    }
}

// MARK: - Root & Reader Display Modifier

private struct EyeCareDisplayModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let eyeCare: EyeCareSettingsStore
    let surface: EyeCareDisplaySurface

    func body(content: Content) -> some View {
        let active = eyeCare.isActive(for: surface)
        let eInkOn = active && eyeCare.eInkEnabled
        let tint = active ? eyeCare.resolvedTintOverlay(isDark: colorScheme == .dark) : nil

        Group {
            if eInkOn {
                content
                    .saturation(0.0)
                    .contrast(eyeCare.eInkContrast)
            } else {
                content
            }
        }
        .overlay {
            if let tint {
                tint.color
                    .opacity(tint.opacity)
                    .blendMode(tint.usesMultiply ? .multiply : .normal)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
        }
    }
}

extension View {
    func eyeCareDisplay(_ eyeCare: EyeCareSettingsStore, surface: EyeCareDisplaySurface) -> some View {
        modifier(EyeCareDisplayModifier(eyeCare: eyeCare, surface: surface))
    }
}
