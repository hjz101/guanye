import CoreText
import Foundation
import Observation
import os
import SwiftUI
import UIKit

/// Thread-safe, nonisolated `Observable` revision beacon so ANY SwiftUI `View.body` calling
/// `.font(.subheadline)` / `.font(.system(...))` automatically subscribes to global font updates
/// in place (without recreating `MainTabView` or popping `NavigationStack`).
final class AppGlobalFontSignal: Observable, @unchecked Sendable {
    static let shared = AppGlobalFontSignal()

    private let registrar = ObservationRegistrar()
    private let lock = OSAllocatedUnfairLock<Int>(initialState: 0)

    var revision: Int {
        registrar.access(self, keyPath: \.revision)
        return lock.withLock { $0 }
    }

    /// Non-tracking read for internal caches that should not create SwiftUI observation edges.
    var revisionSnapshot: Int {
        lock.withLock { $0 }
    }

    func bump() {
        AppResolvedFontCache.shared.clear()
        registrar.withMutation(of: self, keyPath: \.revision) {
            lock.withLock { $0 &+= 1 }
        }
    }
}

/// Fast lock-guarded memoization cache for intercepted SwiftUI `Font` values so every `.font(.body)` /
/// `.font(.subheadline)` / `.font(.system(...))` evaluation is an O(1) dictionary hit with zero
/// repeated `UIFont` / `CTFont` allocations or descriptor lookups.
final class AppResolvedFontCache: @unchecked Sendable {
    static let shared = AppResolvedFontCache()

    struct Key: Hashable, Sendable {
        let revision: Int
        let kind: UInt8      // 0 = fixed size, 1 = textStyle, 2 = unoverridden
        let code: Int        // size*10 or style index
        let weightCode: Int8 // -1 = nil, 0..8 = Font.Weight
        let designCode: Int8 // -1 = nil, 0..3 = Font.Design
    }

    private let lock = OSAllocatedUnfairLock<[Key: Font]>(initialState: [:])

    private init() {
        NotificationCenter.default.addObserver(
            forName: UIContentSizeCategory.didChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clear()
        }
    }

    func value(for key: Key, build: () -> Font) -> Font {
        if let hit = lock.withLock({ $0[key] }) {
            return hit
        }
        let built = build()
        lock.withLock { dict in
            if dict.count >= 512 {
                dict.removeAll(keepingCapacity: true)
            }
            dict[key] = built
        }
        return built
    }

    func clear() {
        lock.withLock { $0.removeAll(keepingCapacity: true) }
    }
}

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
        case .rounded: return "华文圆体 / 圆角字形，温和轻松"
        case .serif: return "宋体 / 冬青明朝衬线，书卷耐看"
        case .kai: return "苹果系统楷体（首次选中自动下载）"
        case .fangsong: return "苹果系统仿宋（首次选中自动下载）"
        case .monospaced: return "等宽对齐数字与标签，工整利落"
        case .custom: return "使用已导入或主题自带的外部字体"
        }
    }

    /// Apple official downloadable Chinese PostScript font names (regular, optional bold).
    var downloadableAppleFontNames: [String] {
        switch self {
        case .rounded: return ["STYuanti-SC-Regular", "STYuanti-SC-Bold"]
        case .serif: return ["STSongti-SC-Regular", "STSongti-SC-Bold"]
        case .kai: return ["STKaitiSC-Regular", "STKaitiSC-Bold"]
        case .fangsong: return ["STFangsong"]
        case .followTheme, .systemDefault, .monospaced, .custom: return []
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
            ensureAppleDownloadableFontIfNeeded(for: preset)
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
    private(set) var isDownloadingSystemFont: Bool = false
    private(set) var downloadStatusMessage: String?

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
        if !self.preset.downloadableAppleFontNames.isEmpty {
            ensureAppleDownloadableFontIfNeeded(for: self.preset)
        }
    }

    func refreshImportedFonts() {
        importedFonts = CustomFontManager.listImportedFonts(defaults: defaults)
        if preset == .custom && !customFontPostScriptName.isEmpty,
           !importedFonts.contains(where: { $0.postScriptName == customFontPostScriptName }) {
            preset = .followTheme
            customFontPostScriptName = ""
        }
        revision &+= 1
        syncGlobalBridges()
    }

    func selectPreset(_ newPreset: AppGlobalFontPreset) {
        downloadStatusMessage = nil
        if newPreset != .custom {
            customFontPostScriptName = ""
        }
        preset = newPreset
        ensureAppleDownloadableFontIfNeeded(for: newPreset)
    }

    func selectCustomFont(postScriptName: String) {
        let trimmed = postScriptName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        downloadStatusMessage = nil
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

    /// Whether a built-in CJK preset already has its primary typeface installed on this iOS device.
    func isBuiltInPresetInstalledLocally(_ candidate: AppGlobalFontPreset) -> Bool {
        guard let primary = candidate.downloadableAppleFontNames.first else { return true }
        return UIFont(name: primary, size: 16) != nil
    }

    /// Resolved regular PostScript name for custom/CJK system font overrides, or `nil` when using system design.
    var resolvedCustomPostScriptName: String? {
        Self.resolvedPostScriptNames(for: preset, customPS: customFontPostScriptName).regular
    }

    var resolvedBoldPostScriptName: String? {
        Self.resolvedPostScriptNames(for: preset, customPS: customFontPostScriptName).bold
    }

    static func resolvedPostScriptNames(
        for candidate: AppGlobalFontPreset,
        customPS: String
    ) -> (regular: String?, bold: String?) {
        switch candidate {
        case .followTheme, .systemDefault, .monospaced:
            return (nil, nil)
        case .rounded:
            if UIFont(name: "STYuanti-SC-Regular", size: 16) != nil {
                let bold = UIFont(name: "STYuanti-SC-Bold", size: 16) != nil ? "STYuanti-SC-Bold" : nil
                return ("STYuanti-SC-Regular", bold)
            }
            return (nil, nil)
        case .serif:
            if UIFont(name: "STSongti-SC-Regular", size: 16) != nil {
                let bold = UIFont(name: "STSongti-SC-Bold", size: 16) != nil ? "STSongti-SC-Bold" : nil
                return ("STSongti-SC-Regular", bold)
            }
            // Preinstalled on every iOS device: genuine CJK Ming/Song serif fallback
            if UIFont(name: "HiraMinProN-W3", size: 16) != nil {
                let bold = UIFont(name: "HiraMinProN-W6", size: 16) != nil ? "HiraMinProN-W6" : nil
                return ("HiraMinProN-W3", bold)
            }
            return (nil, nil)
        case .kai:
            if UIFont(name: "STKaitiSC-Regular", size: 16) != nil {
                let bold = UIFont(name: "STKaitiSC-Bold", size: 16) != nil ? "STKaitiSC-Bold" : nil
                return ("STKaitiSC-Regular", bold)
            }
            if UIFont(name: "Kaiti SC", size: 16) != nil {
                return ("Kaiti SC", nil)
            }
            return (nil, nil)
        case .fangsong:
            if UIFont(name: "STFangsong", size: 16) != nil {
                return ("STFangsong", nil)
            }
            return (nil, nil)
        case .custom:
            let trimmed = customPS.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, UIFont(name: trimmed, size: 16) != nil else { return (nil, nil) }
            return (trimmed, nil)
        }
    }

    /// SwiftUI `.fontDesign(...)` cascaded onto the root window.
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

    /// Renders a sample font strictly for `candidate` (bypassing global override so font picker rows stay distinct).
    func previewFont(for candidate: AppGlobalFontPreset, size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let isBold = (weight == .bold || weight == .semibold || weight == .heavy || weight == .black)
        let names = Self.resolvedPostScriptNames(for: candidate, customPS: customFontPostScriptName)
        if isBold, let bold = names.bold {
            return .custom(bold, size: size)
        }
        if let regular = names.regular {
            return .custom(regular, size: size).weight(weight)
        }
        switch candidate {
        case .followTheme, .systemDefault, .custom:
            return Font.systemUnoverridden(size: size, weight: weight, design: .default)
        case .rounded:
            return Font.systemUnoverridden(size: size, weight: weight, design: .rounded)
        case .serif, .kai, .fangsong:
            return Font.literalSerif(size: size, weight: weight)
        case .monospaced:
            return Font.systemUnoverridden(size: size, weight: weight, design: .monospaced)
        }
    }

    /// Downloads Apple's official on-demand Chinese system fonts (`STKaitiSC`, `STSongti-SC`, `STFangsong`, `STYuanti-SC`)
    /// when selected on a real iOS device where they are not preinstalled in the OS image.
    func ensureAppleDownloadableFontIfNeeded(for targetPreset: AppGlobalFontPreset) {
        let missingNames = targetPreset.downloadableAppleFontNames.filter { UIFont(name: $0, size: 16) == nil }
        guard !missingNames.isEmpty else { return }

        isDownloadingSystemFont = true
        downloadStatusMessage = "正在从苹果字体库下载「\(targetPreset.displayName)」…"

        Self.startCoreTextFontDownload(postScriptNames: missingNames) { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch event {
                case .progress(let percent):
                    guard self.preset == targetPreset else { return }
                    self.isDownloadingSystemFont = true
                    self.downloadStatusMessage = "正在下载「\(targetPreset.displayName)」 \(Int(percent))%…"
                case .finished:
                    self.isDownloadingSystemFont = false
                    self.revision &+= 1
                    self.syncGlobalBridges()
                    if self.preset == targetPreset {
                        if self.isBuiltInPresetInstalledLocally(targetPreset) {
                            self.downloadStatusMessage = "「\(targetPreset.displayName)」已下载并应用到全软件"
                        } else {
                            self.downloadStatusMessage = "当前设备无法获取系统「\(targetPreset.displayName)」，请检查网络或导入本地 .ttf/.otf 字体"
                        }
                    }
                case .failed:
                    self.isDownloadingSystemFont = false
                    if self.preset == targetPreset {
                        self.downloadStatusMessage = "下载「\(targetPreset.displayName)」失败，请联网重试或导入本地 .ttf/.otf 字体"
                    }
                }
            }
        }
    }

    private enum FontDownloadEvent: Sendable {
        case progress(Double)
        case finished
        case failed
    }

    /// Runs `CTFontDescriptorMatchFontDescriptorsWithProgressHandler` in a `nonisolated` context so
    /// CoreText's background queue callback never triggers Swift 6 `@MainActor` isolation assertions.
    nonisolated private static func startCoreTextFontDownload(
        postScriptNames: [String],
        onEvent: @escaping @Sendable (FontDownloadEvent) -> Void
    ) {
        let descriptors: [CTFontDescriptor] = postScriptNames.map { psName in
            CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: psName] as CFDictionary)
        }
        CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors as CFArray, nil) { state, progressInfo in
            let dict = progressInfo as NSDictionary
            let percent = (dict[kCTFontDescriptorMatchingPercentage] as? Double) ?? 0
            switch state {
            case .downloading:
                onEvent(.progress(percent))
            case .didFinish:
                onEvent(.finished)
            case .didFailWithError:
                onEvent(.failed)
            default:
                break
            }
            return true
        }
    }

    func syncGlobalBridges() {
        let names = Self.resolvedPostScriptNames(for: preset, customPS: customFontPostScriptName)
        ThemeDisplayFontBridge.setGlobalOverride(
            preset: preset,
            customPostScriptName: names.regular,
            boldPostScriptName: names.bold
        )
        applyUIKitChromeAppearance(regularPS: names.regular, boldPS: names.bold)
    }

    private func applyUIKitChromeAppearance(regularPS: String?, boldPS: String?) {
        let navTitleFont: UIFont?
        let largeTitleFont: UIFont?
        let tabFont: UIFont?

        if let regularPS {
            navTitleFont = UIFont(name: boldPS ?? regularPS, size: 17) ?? UIFont(name: regularPS, size: 17)
            largeTitleFont = UIFont(name: boldPS ?? regularPS, size: 32) ?? UIFont(name: regularPS, size: 32)
            tabFont = UIFont(name: regularPS, size: 11)
        } else if let design = resolvedFontDesign {
            let uiDesign = Self.uiFontDesign(from: design)
            navTitleFont = Self.makeSystemUIFont(size: 17, weight: .semibold, design: uiDesign)
            largeTitleFont = Self.makeSystemUIFont(size: 32, weight: .bold, design: uiDesign)
            tabFont = Self.makeSystemUIFont(size: 11, weight: .medium, design: uiDesign)
        } else {
            navTitleFont = nil
            largeTitleFont = nil
            tabFont = nil
        }

        let navBar = UINavigationBar.appearance()
        Self.applyNavBarFonts(to: navBar, titleFont: navTitleFont, largeTitleFont: largeTitleFont)

        let tabBarItem = UITabBarItem.appearance()
        if let tabFont {
            tabBarItem.setTitleTextAttributes([.font: tabFont], for: .normal)
            tabBarItem.setTitleTextAttributes([.font: tabFont], for: .selected)
        } else {
            tabBarItem.setTitleTextAttributes(nil, for: .normal)
            tabBarItem.setTitleTextAttributes(nil, for: .selected)
        }

        // Also update already-mounted UINavigationBar / UITabBar instances immediately.
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        for window in windows {
            Self.refreshMountedBars(in: window, titleFont: navTitleFont, largeTitleFont: largeTitleFont, tabFont: tabFont)
        }
    }

    private static func applyNavBarFonts(to navBar: UINavigationBar, titleFont: UIFont?, largeTitleFont: UIFont?) {
        if let titleFont {
            var attrs = navBar.titleTextAttributes ?? [:]
            attrs[.font] = titleFont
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
    }

    private static func refreshMountedBars(
        in view: UIView,
        titleFont: UIFont?,
        largeTitleFont: UIFont?,
        tabFont: UIFont?
    ) {
        if let navBar = view as? UINavigationBar {
            applyNavBarFonts(to: navBar, titleFont: titleFont, largeTitleFont: largeTitleFont)
            for appearance in [navBar.standardAppearance, navBar.scrollEdgeAppearance, navBar.compactAppearance].compactMap({ $0 }) {
                if let titleFont {
                    appearance.titleTextAttributes[.font] = titleFont
                } else {
                    appearance.titleTextAttributes.removeValue(forKey: .font)
                }
                if let largeTitleFont {
                    appearance.largeTitleTextAttributes[.font] = largeTitleFont
                } else {
                    appearance.largeTitleTextAttributes.removeValue(forKey: .font)
                }
            }
            navBar.setNeedsLayout()
        } else if let tabBar = view as? UITabBar {
            for item in tabBar.items ?? [] {
                if let tabFont {
                    item.setTitleTextAttributes([.font: tabFont], for: .normal)
                    item.setTitleTextAttributes([.font: tabFont], for: .selected)
                } else {
                    item.setTitleTextAttributes(nil, for: .normal)
                    item.setTitleTextAttributes(nil, for: .selected)
                }
            }
            tabBar.setNeedsLayout()
        }
        for subview in view.subviews {
            refreshMountedBars(in: subview, titleFont: titleFont, largeTitleFont: largeTitleFont, tabFont: tabFont)
        }
    }

    nonisolated static func uiFontDesign(from design: Font.Design) -> UIFontDescriptor.SystemDesign {
        switch design {
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        default: return .default
        }
    }

    nonisolated static func uiFontWeight(from weight: Font.Weight) -> UIFont.Weight {
        switch weight {
        case .ultraLight: return .ultraLight
        case .thin: return .thin
        case .light: return .light
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        case .black: return .black
        default: return .regular
        }
    }

    nonisolated static func makeSystemUIFont(
        size: CGFloat,
        weight: UIFont.Weight,
        design: UIFontDescriptor.SystemDesign
    ) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        if design != .default, let desc = base.fontDescriptor.withDesign(design) {
            return UIFont(descriptor: desc, size: size)
        }
        return base
    }
}

// MARK: - App-Wide SwiftUI Font Interception (UI Chrome Only; Reader CoreText Stays Isolated)

extension Font {
    /// Native system font builder that bypasses `AppGlobalFontStore` overrides (zero recursion).
    static func systemUnoverridden(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> Font {
        let uiFont = AppGlobalFontStore.makeSystemUIFont(
            size: size,
            weight: AppGlobalFontStore.uiFontWeight(from: weight),
            design: AppGlobalFontStore.uiFontDesign(from: design)
        )
        return Font(uiFont as CTFont)
    }

    private static func styleMetrics(for style: Font.TextStyle) -> (baseSize: CGFloat, uiStyle: UIFont.TextStyle, defaultBold: Bool) {
        switch style {
        case .largeTitle: return (34, .largeTitle, false)
        case .title: return (28, .title1, false)
        case .title2: return (22, .title2, false)
        case .title3: return (20, .title3, false)
        case .headline: return (17, .headline, true)
        case .subheadline: return (15, .subheadline, false)
        case .body: return (17, .body, false)
        case .callout: return (16, .callout, false)
        case .footnote: return (13, .footnote, false)
        case .caption: return (12, .caption1, false)
        case .caption2: return (11, .caption2, false)
        @unknown default: return (17, .body, false)
        }
    }

    private static func isBoldWeight(_ weight: Font.Weight?) -> Bool {
        guard let weight else { return false }
        return weight == .semibold || weight == .bold || weight == .heavy || weight == .black
    }

    private static func weightCode(_ weight: Font.Weight?) -> Int8 {
        guard let weight else { return -1 }
        switch weight {
        case .ultraLight: return 0
        case .thin: return 1
        case .light: return 2
        case .regular: return 3
        case .medium: return 4
        case .semibold: return 5
        case .bold: return 6
        case .heavy: return 7
        case .black: return 8
        default: return 3
        }
    }

    private static func designCode(_ design: Font.Design?) -> Int8 {
        guard let design else { return -1 }
        switch design {
        case .default: return 0
        case .rounded: return 1
        case .serif: return 2
        case .monospaced: return 3
        @unknown default: return 0
        }
    }

    private static func styleCode(_ style: Font.TextStyle) -> Int {
        switch style {
        case .largeTitle: return 0
        case .title: return 1
        case .title2: return 2
        case .title3: return 3
        case .headline: return 4
        case .subheadline: return 5
        case .body: return 6
        case .callout: return 7
        case .footnote: return 8
        case .caption: return 9
        case .caption2: return 10
        @unknown default: return 6
        }
    }

    static func system(
        size: CGFloat,
        weight: Font.Weight? = nil,
        design: Font.Design? = nil
    ) -> Font {
        // Explicit monospaced callers (hex colors, logs, counters) preserve monospace alignment.
        if design == .monospaced {
            let key = AppResolvedFontCache.Key(
                revision: 0,
                kind: 2,
                code: Int((size * 10).rounded()),
                weightCode: weightCode(weight ?? .regular),
                designCode: 3
            )
            return AppResolvedFontCache.shared.value(for: key) {
                Font.systemUnoverridden(size: size, weight: weight ?? .regular, design: .monospaced)
            }
        }

        let rev = AppGlobalFontSignal.shared.revision
        let key = AppResolvedFontCache.Key(
            revision: rev,
            kind: 0,
            code: Int((size * 10).rounded()),
            weightCode: weightCode(weight),
            designCode: designCode(design)
        )
        return AppResolvedFontCache.shared.value(for: key) {
            let state = ThemeDisplayFontBridge.currentState
            let bold = isBoldWeight(weight)

            if state.globalPreset != .followTheme,
               let psName = state.resolvedPostScriptName(isBold: bold) {
                var custom = Font.custom(psName, size: size)
                if let weight { custom = custom.weight(weight) }
                return custom
            }

            let effectiveDesign: Font.Design = {
                switch state.globalPreset {
                case .rounded: return .rounded
                case .monospaced: return .monospaced
                case .serif, .kai, .fangsong: return .serif
                case .followTheme, .systemDefault, .custom: return design ?? .default
                }
            }()
            return Font.systemUnoverridden(size: size, weight: weight ?? .regular, design: effectiveDesign)
        }
    }

    static func system(
        _ style: Font.TextStyle,
        design: Font.Design? = nil,
        weight: Font.Weight? = nil
    ) -> Font {
        if design == .monospaced {
            let key = AppResolvedFontCache.Key(
                revision: 0,
                kind: 2,
                code: 1000 + styleCode(style),
                weightCode: weightCode(weight),
                designCode: 3
            )
            return AppResolvedFontCache.shared.value(for: key) {
                let metrics = styleMetrics(for: style)
                let preferred = UIFont.preferredFont(forTextStyle: metrics.uiStyle)
                return Font.systemUnoverridden(
                    size: preferred.pointSize,
                    weight: weight ?? (metrics.defaultBold ? .semibold : .regular),
                    design: .monospaced
                )
            }
        }

        let rev = AppGlobalFontSignal.shared.revision
        let key = AppResolvedFontCache.Key(
            revision: rev,
            kind: 1,
            code: styleCode(style),
            weightCode: weightCode(weight),
            designCode: designCode(design)
        )
        return AppResolvedFontCache.shared.value(for: key) {
            let metrics = styleMetrics(for: style)
            let state = ThemeDisplayFontBridge.currentState
            let bold = weight.map { isBoldWeight($0) } ?? metrics.defaultBold

            if state.globalPreset != .followTheme,
               let psName = state.resolvedPostScriptName(isBold: bold) {
                var custom = Font.custom(psName, size: metrics.baseSize, relativeTo: style)
                if let weight {
                    custom = custom.weight(weight)
                } else if metrics.defaultBold {
                    custom = custom.weight(.semibold)
                }
                return custom
            }

            let preferred = UIFont.preferredFont(forTextStyle: metrics.uiStyle)
            let effectiveDesign: Font.Design = {
                switch state.globalPreset {
                case .rounded: return .rounded
                case .monospaced: return .monospaced
                case .serif, .kai, .fangsong: return .serif
                case .followTheme, .systemDefault, .custom: return design ?? .default
                }
            }()
            let resolvedWeight = weight ?? (metrics.defaultBold ? .semibold : .regular)
            return Font.systemUnoverridden(size: preferred.pointSize, weight: resolvedWeight, design: effectiveDesign)
        }
    }

    static var largeTitle: Font { system(.largeTitle) }
    static var title: Font { system(.title) }
    static var title2: Font { system(.title2) }
    static var title3: Font { system(.title3) }
    static var headline: Font { system(.headline) }
    static var subheadline: Font { system(.subheadline) }
    static var body: Font { system(.body) }
    static var callout: Font { system(.callout) }
    static var footnote: Font { system(.footnote) }
    static var caption: Font { system(.caption) }
    static var caption2: Font { system(.caption2) }
}

#if DEBUG
/// Helper views compiled inside the `NovelReader` module so unit tests can pixel-verify
/// that standard `.font(.subheadline)` / `.font(.system(...))` calls obey `AppGlobalFontStore`.
enum AppGlobalFontTestHarness {
    static func subheadlineText(_ string: String, bold: Bool = false) -> some View {
        Text(string)
            .font(bold ? .subheadline.weight(.bold) : .subheadline)
            .foregroundStyle(.black)
    }

    static func symbolIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.black)
    }
}
#endif
