import Foundation
import Observation

/// Dedicated persistent store for the standalone 「语境排版」 (Contextual Typesetting) section.
/// Allows readers to toggle Liquid Glass dialogue bubbles and contextual paragraph cards directly
/// from Settings or the Reader without having to duplicate a built-in ThemePack first.
/// When `overrideTheme` is `false`, the active `ThemePack.readerPaper` remains the source of truth.
@Observable
@MainActor
final class ContextualTypesettingStore {
    static let shared = ContextualTypesettingStore()

    private enum Keys {
        static let overrideTheme = "reader.contextual.overrideTheme.v1"
        static let dialogueStyle = "reader.contextual.dialogueStyle.v1"
        static let stripQuotes = "reader.contextual.stripQuotes.v1"
        static let dialogueColorHex = "reader.contextual.dialogueColorHex.v1"
        static let immersiveEffects = "reader.contextual.immersiveEffects.v1"
    }

    private let defaults: UserDefaults

    var overrideTheme: Bool {
        didSet { defaults.set(overrideTheme, forKey: Keys.overrideTheme) }
    }

    var dialogueHighlightStyle: DialogueHighlightStyle {
        didSet { defaults.set(dialogueHighlightStyle.rawValue, forKey: Keys.dialogueStyle) }
    }

    var dialogueBubbleStripQuotes: Bool {
        didSet { defaults.set(dialogueBubbleStripQuotes, forKey: Keys.stripQuotes) }
    }

    var dialogueColorHex: String? {
        didSet {
            if let dialogueColorHex, !dialogueColorHex.isEmpty {
                defaults.set(dialogueColorHex, forKey: Keys.dialogueColorHex)
            } else {
                defaults.removeObject(forKey: Keys.dialogueColorHex)
            }
        }
    }

    var immersiveEffects: ImmersiveReadingEffectsConfig {
        didSet {
            if let data = try? JSONEncoder().encode(immersiveEffects) {
                defaults.set(data, forKey: Keys.immersiveEffects)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.overrideTheme = defaults.bool(forKey: Keys.overrideTheme)
        self.dialogueHighlightStyle = DialogueHighlightStyle(
            rawValue: defaults.string(forKey: Keys.dialogueStyle) ?? ""
        ) ?? .textColor
        self.dialogueBubbleStripQuotes = defaults.object(forKey: Keys.stripQuotes) as? Bool ?? true
        self.dialogueColorHex = defaults.string(forKey: Keys.dialogueColorHex)
        if let data = defaults.data(forKey: Keys.immersiveEffects),
           let decoded = try? JSONDecoder().decode(ImmersiveReadingEffectsConfig.self, from: data) {
            self.immersiveEffects = decoded
        } else {
            self.immersiveEffects = .default
        }
    }

    /// Snapshots the active theme's contextual settings before applying a user edit,
    /// so flipping one switch preserves the theme's other contextual settings.
    func beginOverrideIfNeeded(from themePaper: ReaderPaperThemeConfig) {
        guard !overrideTheme else { return }
        dialogueHighlightStyle = themePaper.dialogueHighlightStyle
        dialogueBubbleStripQuotes = themePaper.dialogueBubbleStripQuotes
        dialogueColorHex = themePaper.dialogueColorHex
        immersiveEffects = themePaper.immersiveEffects
        overrideTheme = true
    }

    func resetToFollowTheme() {
        overrideTheme = false
    }

    func resolvedDialogueStyle(themePaper: ReaderPaperThemeConfig) -> DialogueHighlightStyle {
        overrideTheme ? dialogueHighlightStyle : themePaper.dialogueHighlightStyle
    }

    func resolvedStripQuotes(themePaper: ReaderPaperThemeConfig) -> Bool {
        overrideTheme ? dialogueBubbleStripQuotes : themePaper.dialogueBubbleStripQuotes
    }

    func resolvedDialogueColorHex(themePaper: ReaderPaperThemeConfig) -> String? {
        overrideTheme ? (dialogueColorHex ?? themePaper.dialogueColorHex) : themePaper.dialogueColorHex
    }

    func resolvedImmersiveEffects(themePaper: ReaderPaperThemeConfig) -> ImmersiveReadingEffectsConfig {
        overrideTheme ? immersiveEffects : themePaper.immersiveEffects
    }

    func enabledFeatureCount(themePaper: ReaderPaperThemeConfig) -> Int {
        let style = resolvedDialogueStyle(themePaper: themePaper)
        let fx = resolvedImmersiveEffects(themePaper: themePaper)
        var count = 0
        if style != .textColor { count += 1 }
        if fx.thoughtBubblesEnabled { count += 1 }
        if fx.systemAndLetterCardsEnabled { count += 1 }
        if fx.poetryCardsEnabled { count += 1 }
        if fx.sceneTransitionDividersEnabled { count += 1 }
        if fx.hotParagraphGlowBarEnabled { count += 1 }
        if fx.emotionVolumeEnabled { count += 1 }
        return count
    }

    func statusBadgeText(themePaper: ReaderPaperThemeConfig) -> String {
        let count = enabledFeatureCount(themePaper: themePaper)
        if count == 0 { return "未开启" }
        if count == 7 { return "全部开启" }
        return "\(count) 项开启"
    }
}
