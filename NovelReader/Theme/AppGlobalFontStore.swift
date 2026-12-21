import Foundation
import Observation
import SwiftUI
import UIKit

/// Built-in and custom font choices for the **application UI chrome** (navigation bars, tabs,
/// bookshelf cards, settings, discover, and modals).
/// Completely independent from `ReaderSettingsStore` reading prose typography.
enum AppGlobalFontPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case followTheme = "followTheme"
    case systemDefault = "systemDefault"
    case rounded = "rounded"
    case serif = "serif"
    case kai = "kai"
    case fangsong = "fangsong"
    case monospaced = "monospaced"
    case custom = "custom"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .followTheme: return "跟随主题"
        case .systemDefault: return "系统默认"
        case .rounded: return "圆润黑体"
        case .serif: return "经典宋体"
        case .kai: return "楷体手写"
        case .fangsong: return "仿宋清雅"
        case .monospaced: return "等宽字体"
        case .custom: return "自定义字体"
        }
    }

    var previewSubtitle: String {
        switch self {
        case .followTheme: return "随当前主题的标题字体风格自动切换"
        case .systemDefault: return "iOS 原生苹方 / SF Pro，清爽利落"
        case .rounded: return "温和圆角字形，轻松柔和"
        case .serif: return "书卷衬线韵味，沉稳耐看"
        case .kai: return "温润楷书笔意，古典雅致"
        case .fangsong: return "清瘦仿宋排版，文雅克制"
        case .monospaced: return "等宽对齐数字与标签，工整利落"
        case .custom: return "使用已导入或主题自带的外部字体"
        }
    }

    /// Standard presets shown in the built-in grid (`.custom` is selected via the imported font list).
    static var builtInChoices: [AppGlobalFontPreset] {
        [.followTheme, .systemDefault, .rounded, .serif, .kai, .fangsong, .monospaced]
    }
}

/// Persistent observable store for the app-wide UI font (strictly separated from Reader prose font).
@Observable
@MainActor
final class AppGlobalFontStore {
    static let shared = AppGlobalFontStore()

    enum Keys {
        static let preset = "app.globalFontPreset.v1"
        static let customFontPSName = "app.globalCustomFontPSName.v1"
    }

    private let defaults: UserDefaults

    var preset: AppGlobalFontPreset {
        didSet {
            defaults.set(preset.rawValue, forKey: Keys.preset)
            revision &+= 1
            syncGlobalBridges()
        }
    }

    /// PostScript name of the selected `.ttf`/`.otf`/`.ttc` font when `preset == .custom`.
    var customFontPostScriptName: String {
        didSet {
            defaults.set(customFontPostScriptName, forKey: Keys.customFontPSName)
            revision &+= 1
            syncGlobalBridges()
        }
    }

    private(set) var importedFonts: [ImportedFont] = []
    private(set) var revision: Int = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let rawPreset = defaults.string(forKey: Keys.preset) ?? AppGlobalFontPreset.followTheme.rawValue
        self.preset = AppGlobalFontPreset(rawValue: rawPreset) ?? .followTheme
        self.customFontPostScriptName = defaults.string(forKey: Keys.customFontPSName) ?? ""
        self.importedFonts = CustomFontManager.listImportedFonts(defaults: defaults)
        if self.preset == .custom && !self.customFontPostScriptName.isEmpty,
           !self.importedFonts.contains(where: { $0.postScriptName == self.customFontPostScriptName }) {
            self.preset = .followTheme
            self.customFontPostScriptName = ""
        }
        syncGlobalBridges()
    }

    func refreshImportedFonts() {
        importedFonts = CustomFontManager.listImportedFonts(defaults: defaults)
        if preset == .custom && !customFontPostScriptName.isEmpty,
           !importedFonts.contains(where: { $0.postScriptName == customFontPostScriptName }) {
            preset = .followTheme
            customFontPostScriptName = ""
        }
        revision &+= 1
    }

    func selectPreset(_ newPreset: AppGlobalFontPreset) {
        if newPreset != .custom {
            customFontPostScriptName = ""
        }
        preset = newPreset
    }

    func selectCustomFont(postScriptName: String) {
        let trimmed = postScriptName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        refreshImportedFonts()
        customFontPostScriptName = trimmed
        preset = .custom
    }

    func reloadFromDefaults() {
        let rawPreset = defaults.string(forKey: Keys.preset) ?? AppGlobalFontPreset.followTheme.rawValue
        let nextPreset = AppGlobalFontPreset(rawValue: rawPreset) ?? .followTheme
        let nextPS = defaults.string(forKey: Keys.customFontPSName) ?? ""
        importedFonts = CustomFontManager.listImportedFonts(defaults: defaults)
        if nextPreset == .custom && !nextPS.isEmpty && !importedFonts.contains(where: { $0.postScriptName == nextPS }) {
            preset = .followTheme
            customFontPostScriptName = ""
        } else {
            customFontPostScriptName = nextPS
            preset = nextPreset
        }
    }

    var currentDisplayName: String {
        if preset == .custom,
           !customFontPostScriptName.isEmpty,
           let matched = importedFonts.first(where: { $0.postScriptName == customFontPostScriptName }) {
            return matched.displayName
        }
        return preset.displayName
    }

    /// Resolved PostScript name for custom/CJK system font overrides, or `nil` when using `Font.Design`.
    var resolvedCustomPostScriptName: String? {
        switch preset {
        case .followTheme, .systemDefault, .rounded, .monospaced:
            return nil
        case .serif:
            return UIFont(name: "STSongti-SC-Regular", size: 16) != nil ? "STSongti-SC-Regular" : nil
        case .kai:
            if UIFont(name: "STKaitiSC-Regular", size: 16) != nil { return "STKaitiSC-Regular" }
            if UIFont(name: "Kaiti SC", size: 16) != nil { return "Kaiti SC" }
            return nil
        case .fangsong:
            if UIFont(name: "STFangsong", size: 16) != nil { return "STFangsong" }
            return nil
        case .custom:
            let trimmed = customFontPostScriptName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, UIFont(name: trimmed, size: 16) != nil else { return nil }
            return trimmed
        }
    }

    /// SwiftUI `.fontDesign(...)` cascaded onto the root window so every dynamic text style updates natively.
    var resolvedFontDesign: Font.Design? {
        switch preset {
        case .followTheme: return nil
        case .systemDefault: return .default
        case .rounded: return .rounded
        case .serif, .kai, .fangsong: return .serif
        case .monospaced: return .monospaced
        case .custom: return nil
        }
    }

    /// SwiftUI `.environment(\.font, ...)` cascaded onto unstyled text, menus, pickers, and buttons.
    var resolvedEnvironmentFont: Font? {
        if let psName = resolvedCustomPostScriptName {
            return .custom(psName, size: 16, relativeTo: .body)
        }
        return nil
    }

    func previewFont(for candidate: AppGlobalFontPreset, size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch candidate {
        case .followTheme, .systemDefault:
            return .system(size: size, weight: weight, design: .default)
        case .rounded:
            return .system(size: size, weight: weight, design: .rounded)
        case .serif:
            return .literalSerif(size: size, weight: weight)
        case .kai:
            if UIFont(name: "STKaitiSC-Regular", size: size) != nil {
                return .custom("STKaitiSC-Regular", size: size)
            }
            return .system(size: size, weight: weight, design: .serif)
        case .fangsong:
            if UIFont(name: "STFangsong", size: size) != nil {
                return .custom("STFangsong", size: size)
            }
            return .system(size: size, weight: weight, design: .serif)
        case .monospaced:
            return .system(size: size, weight: weight, design: .monospaced)
        case .custom:
            if !customFontPostScriptName.isEmpty {
                return .custom(customFontPostScriptName, size: size)
            }
            return .system(size: size, weight: weight, design: .default)
        }
    }

    func syncGlobalBridges() {
        ThemeDisplayFontBridge.setGlobalOverride(
            preset: preset,
            customPostScriptName: resolvedCustomPostScriptName
        )
        applyUIKitChromeAppearance()
    }

    private func applyUIKitChromeAppearance() {
        let navTitleFont: UIFont?
        let largeTitleFont: UIFont?
        let tabFont: UIFont?

        if let psName = resolvedCustomPostScriptName {
            navTitleFont = UIFont(name: psName, size: 17)
            largeTitleFont = UIFont(name: psName, size: 32)
            tabFont = UIFont(name: psName, size: 11)
        } else if let design = resolvedFontDesign {
            let uiDesign: UIFontDescriptor.SystemDesign = {
                switch design {
                case .rounded: return .rounded
                case .serif: return .serif
                case .monospaced: return .monospaced
                default: return .default
                }
            }()
            func makeSystem(_ size: CGFloat, weight: UIFont.Weight) -> UIFont {
                let base = UIFont.systemFont(ofSize: size, weight: weight)
                if let desc = base.fontDescriptor.withDesign(uiDesign) {
                    return UIFont(descriptor: desc, size: size)
                }
                return base
            }
            navTitleFont = makeSystem(17, weight: .semibold)
            largeTitleFont = makeSystem(32, weight: .bold)
            tabFont = makeSystem(11, weight: .medium)
        } else {
            navTitleFont = nil
            largeTitleFont = nil
            tabFont = nil
        }

        let navBar = UINavigationBar.appearance()
        if let navTitleFont {
            var attrs = navBar.titleTextAttributes ?? [:]
            attrs[.font] = navTitleFont
            navBar.titleTextAttributes = attrs
        } else {
            navBar.titleTextAttributes?.removeValue(forKey: .font)
        }
        if let largeTitleFont {
            var attrs = navBar.largeTitleTextAttributes ?? [:]
            attrs[.font] = largeTitleFont
            navBar.largeTitleTextAttributes = attrs
        } else {
            navBar.largeTitleTextAttributes?.removeValue(forKey: .font)
        }

        let tabBarItem = UITabBarItem.appearance()
        if let tabFont {
            tabBarItem.setTitleTextAttributes([.font: tabFont], for: .normal)
            tabBarItem.setTitleTextAttributes([.font: tabFont], for: .selected)
        } else {
            tabBarItem.setTitleTextAttributes(nil, for: .normal)
            tabBarItem.setTitleTextAttributes(nil, for: .selected)
        }
    }
}
