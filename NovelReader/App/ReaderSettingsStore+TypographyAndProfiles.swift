import CoreGraphics
import CoreText
import Foundation
import SwiftUI
import UIKit

extension ReaderSettingsStore {
    func reloadSyncedPreferencesFromDefaults() {
        let storedPreload = defaults.object(forKey: Keys.chapterPreloadCount) as? Int
        let nextPreload = Self.clampedChapterPreloadCount(storedPreload ?? Self.defaultChapterPreloadCount)
        if chapterPreloadCount != nextPreload {
            chapterPreloadCount = nextPreload
        }
        let nextTab = defaults.object(forKey: Keys.tabBarFourPlusOneEnabled) as? Bool ?? false
        if tabBarFourPlusOneEnabled != nextTab {
            tabBarFourPlusOneEnabled = nextTab
        }
        let nextDualCol = defaults.object(forKey: Keys.landscapeDualColumn) as? Bool ?? true
        if landscapeDualColumnEnabled != nextDualCol {
            landscapeDualColumnEnabled = nextDualCol
        }
        let nextDiscoverOrder = Self.deduplicatedSourceURLs(defaults.stringArray(forKey: Keys.discoverSourceOrder) ?? [])
        if discoverSourceOrder != nextDiscoverOrder {
            discoverSourceOrder = nextDiscoverOrder
        }
        let nextProgressStyle = BookshelfProgressStyle(
            rawValue: defaults.string(forKey: Keys.shelfProgressStyle) ?? ""
        ) ?? .glassRing
        if shelfProgressStyle != nextProgressStyle {
            shelfProgressStyle = nextProgressStyle
        }
        let nextTuning = PageTurnTuning(
            speedScale: (defaults.object(forKey: Keys.pageTurnSpeedScale) as? Double) ?? PageTurnTuning.default.speedScale,
            responsiveness: (defaults.object(forKey: Keys.pageTurnResponsiveness) as? Double) ?? PageTurnTuning.default.responsiveness,
            animationIntensity: (defaults.object(forKey: Keys.pageTurnAnimationIntensity) as? Double) ?? PageTurnTuning.default.animationIntensity
        )
        if pageTurnTuning != nextTuning {
            pageTurnTuning = nextTuning
        }
        if let profileData = defaults.data(forKey: Keys.bookProfiles),
           let decodedProfiles = try? JSONDecoder().decode([String: BookReadingProfile].self, from: profileData),
           bookProfiles != decodedProfiles {
            bookProfiles = decodedProfiles
        }
    }

    // MARK: - Per-Book Reading Profile Management

    func persistBookProfiles() {
        if bookProfiles.isEmpty {
            defaults.removeObject(forKey: Keys.bookProfiles)
        } else if let data = try? JSONEncoder().encode(bookProfiles) {
            defaults.set(data, forKey: Keys.bookProfiles)
        }
    }

    func activateBookScope(_ bookID: UUID?) {
        activeScopedBookID = bookID
    }

    func deactivateBookScope(_ bookID: UUID) {
        if activeScopedBookID == bookID {
            activeScopedBookID = nil
        }
    }

    func hasBookProfile(for bookID: UUID?) -> Bool {
        guard let bookID else { return false }
        return bookProfiles[bookID.uuidString] != nil
    }

    func bookProfile(for bookID: UUID?) -> BookReadingProfile? {
        guard let bookID else { return nil }
        return bookProfiles[bookID.uuidString]
    }

    /// Snapshots current global defaults into a dedicated per-book profile when enabled,
    /// or removes the override when disabled so the book falls back to global settings.
    func setBookProfileEnabled(_ enabled: Bool, for bookID: UUID) {
        let key = bookID.uuidString
        if enabled {
            guard bookProfiles[key] == nil else { return }
            bookProfiles[key] = BookReadingProfile(
                fontFamily: globalFontFamily,
                customFontPostScriptName: globalCustomFontPostScriptName,
                fontSize: globalFontSize,
                lineSpacing: globalLineSpacing,
                paragraphSpacing: globalParagraphSpacing,
                leftMargin: globalLeftMargin,
                rightMargin: globalRightMargin,
                topMargin: globalTopMargin,
                bottomMargin: globalBottomMargin,
                letterSpacing: globalLetterSpacing,
                firstLineIndentEnabled: globalFirstLineIndentEnabled,
                textAlignment: globalTextAlignment,
                pageTurnMode: globalPageTurnMode,
                chineseScriptMode: globalChineseScriptMode,
                replaceRulesEnabled: true
            )
            persistBookProfiles()
        } else {
            guard bookProfiles.removeValue(forKey: key) != nil else { return }
            persistBookProfiles()
        }
    }

    func updateBookProfile(for bookID: UUID, _ mutate: (inout BookReadingProfile) -> Void) {
        let key = bookID.uuidString
        guard var profile = bookProfiles[key] else { return }
        mutate(&profile)
        bookProfiles[key] = profile
        persistBookProfiles()
    }

    func effectivePageTurnMode(for bookID: UUID?) -> PageTurnMode {
        if eyeCare.isEnabled && eyeCare.eInkEnabled && eyeCare.eInkAutoFlashTransition {
            return .eInkFlash
        }
        if let profile = bookProfile(for: bookID) {
            return profile.pageTurnMode
        }
        return globalPageTurnMode
    }

    func chineseScriptMode(for bookID: UUID?) -> ChineseScriptMode {
        bookProfile(for: bookID)?.chineseScriptMode ?? globalChineseScriptMode
    }

    func replaceRulesEnabled(for bookID: UUID?) -> Bool {
        bookProfile(for: bookID)?.replaceRulesEnabled ?? true
    }

    static func deduplicatedSourceURLs(_ urls: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(urls.count)
        for raw in urls {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    func sortSourcesForDiscover(_ sources: [LegadoBookSource]) -> [LegadoBookSource] {
        guard sources.count > 1 else { return sources }
        let indexByURL = Dictionary(uniqueKeysWithValues: discoverSourceOrder.enumerated().map { ($1, $0) })
        return sources.sorted { lhs, rhs in
            let lRank = indexByURL[lhs.bookSourceUrl]
            let rRank = indexByURL[rhs.bookSourceUrl]
            if let lRank, let rRank, lRank != rRank {
                return lRank < rRank
            }
            if lRank != nil && rRank == nil { return true }
            if lRank == nil && rRank != nil { return false }
            if let lCustom = lhs.customOrder, let rCustom = rhs.customOrder, lCustom != rCustom {
                return lCustom < rCustom
            }
            if lhs.customOrder != nil && rhs.customOrder == nil { return true }
            if lhs.customOrder == nil && rhs.customOrder != nil { return false }
            let nameCmp = lhs.bookSourceName.localizedStandardCompare(rhs.bookSourceName)
            if nameCmp != .orderedSame {
                return nameCmp == .orderedAscending
            }
            return lhs.bookSourceUrl < rhs.bookSourceUrl
        }
    }

    func moveDiscoverSources(current: [LegadoBookSource], fromOffsets: IndexSet, toOffset: Int) {
        var urls = sortSourcesForDiscover(current).map(\.bookSourceUrl)
        urls.move(fromOffsets: fromOffsets, toOffset: toOffset)
        discoverSourceOrder = urls
    }

    func pinDiscoverSourceToTop(_ sourceURL: String, current: [LegadoBookSource]) {
        var urls = sortSourcesForDiscover(current).map(\.bookSourceUrl)
        urls.removeAll { $0 == sourceURL }
        urls.insert(sourceURL, at: 0)
        discoverSourceOrder = urls
    }

    func resetDiscoverSourceOrder() {
        discoverSourceOrder = []
    }

    func applyTapZonePreset(_ preset: TapZonePreset) {
        tapZones = preset.configuration
        tapPagingLayout = .standard
        // The legacy layout no longer drives taps once a custom grid exists; keep the preset name
        // readable in old UI that still shows `tapPagingLayout`.
        switch preset {
        case .leftHanded: tapPagingLayout = .leftHanded
        case .fullScreenNext: tapPagingLayout = .oneHandForward
        case .classic, .vertical: tapPagingLayout = .standard
        }
    }

    func refreshImportedFonts() {
        importedFonts = CustomFontManager.listImportedFonts(defaults: defaults)
        let validNames = Set(importedFonts.map(\.postScriptName))
        if !globalCustomFontPostScriptName.isEmpty && !validNames.contains(globalCustomFontPostScriptName) {
            globalCustomFontPostScriptName = ""
        }
        var changedProfiles = false
        for (key, var profile) in bookProfiles where !profile.customFontPostScriptName.isEmpty && !validNames.contains(profile.customFontPostScriptName) {
            profile.customFontPostScriptName = ""
            bookProfiles[key] = profile
            changedProfiles = true
        }
        if changedProfiles {
            persistBookProfiles()
        }
    }

    /// Theme-pack selection is based on the base theme. Linked paper colors may be darker or
    /// lighter than the base, so deciding `effectiveIsDark` from them would recurse.
    var baseIsDark: Bool {
        if theme == .custom {
            return (UIColor(hexString: customBackgroundHex) ?? theme.backgroundUIColor).isPerceivedDark
        }
        return theme.isDark
    }

    /// Active `ThemePack` matching the reader's current Light/Dark state (honors per-book binding,
    /// then independent reader theme pack, then global theme).
    var readerActivePack: ThemePack {
        themeManager.effectiveReaderPack(for: baseIsDark ? .dark : .light)
    }

    /// True when the active ThemePack defines linked paper colors AND the reader is following it.
    var isUsingThemeLinkedPaperColors: Bool {
        guard followThemePaperColors else { return false }
        return readerActivePack.readerPaper.resolvedPaperHexPair(isDark: baseIsDark) != nil
    }

    var isEInkHighContrastPaperActive: Bool {
        eyeCare.isEnabled && eyeCare.eInkEnabled && eyeCare.eInkHighContrastPaper
    }

    var effectivePageTurnMode: PageTurnMode {
        if eyeCare.isEnabled && eyeCare.eInkEnabled && eyeCare.eInkAutoFlashTransition {
            return .eInkFlash
        }
        return pageTurnMode
    }

    var effectiveBackgroundUIColor: UIColor {
        if isEInkHighContrastPaperActive {
            let hex = baseIsDark ? EyeCareSettingsStore.eInkDarkPaperHex : EyeCareSettingsStore.eInkLightPaperHex
            if let col = UIColor(hexString: hex) { return col }
        }
        if followThemePaperColors,
           let linked = readerActivePack.readerPaper.resolvedPaperHexPair(isDark: baseIsDark),
           let col = UIColor(hexString: linked.backgroundHex) {
            return col
        }
        if theme == .custom, let custom = UIColor(hexString: customBackgroundHex) {
            return custom
        }
        return theme.backgroundUIColor
    }

    var effectiveTextUIColor: UIColor {
        if isEInkHighContrastPaperActive {
            let hex = baseIsDark ? EyeCareSettingsStore.eInkDarkInkHex : EyeCareSettingsStore.eInkLightInkHex
            if let col = UIColor(hexString: hex) { return col }
        }
        if followThemePaperColors,
           let linked = readerActivePack.readerPaper.resolvedPaperHexPair(isDark: baseIsDark),
           let col = UIColor(hexString: linked.textHex) {
            return col
        }
        if theme == .custom, let custom = UIColor(hexString: customTextHex) {
            return custom
        }
        return theme.textUIColor
    }

    var effectiveIsDark: Bool {
        // The rendered decorations/highlights must match the paper actually on screen,
        // even when a light base theme links to a dark paper from a theme pack.
        effectiveBackgroundUIColor.isPerceivedDark
    }

    var readerPalette: AppSkinPalette {
        themeManager.resolvedReaderPalette(colorScheme: effectiveIsDark ? .dark : .light)
    }

    var effectiveBackgroundColor: Color { Color(uiColor: effectiveBackgroundUIColor) }
    var effectiveTextColor: Color { Color(uiColor: effectiveTextUIColor) }

    var activeFontDisplayName: String {
        if !customFontPostScriptName.isEmpty,
           let matched = importedFonts.first(where: { $0.postScriptName == customFontPostScriptName }) {
            return matched.displayName
        }
        return fontFamily.displayName
    }

    var typographyConfig: ReaderTypographyConfig {
        typographyConfig(forBookTitle: "")
    }

    func typographyConfig(forBookTitle bookTitle: String) -> ReaderTypographyConfig {
        typographyConfig(forBookID: activeScopedBookID, bookTitle: bookTitle)
    }

    func typographyConfig(forBookID bookID: UUID?, bookTitle: String) -> ReaderTypographyConfig {
        let profile = bookProfile(for: bookID)
        let resolvedFontFamily = profile?.fontFamily ?? globalFontFamily
        let resolvedCustomFontPS = profile?.customFontPostScriptName ?? globalCustomFontPostScriptName
        let resolvedFontSize = profile?.fontSize ?? globalFontSize
        let resolvedLineSpacing = profile?.lineSpacing ?? globalLineSpacing
        let resolvedParagraphSpacing = profile?.paragraphSpacing ?? globalParagraphSpacing
        let resolvedLeftMargin = profile?.leftMargin ?? globalLeftMargin
        let resolvedRightMargin = profile?.rightMargin ?? globalRightMargin
        let resolvedTopMargin = profile?.topMargin ?? globalTopMargin
        let resolvedBottomMargin = profile?.bottomMargin ?? globalBottomMargin
        let resolvedLetterSpacingVal = profile?.letterSpacing ?? globalLetterSpacing
        let resolvedIndent = profile?.firstLineIndentEnabled ?? globalFirstLineIndentEnabled
        let resolvedAlignment = profile?.textAlignment ?? globalTextAlignment

        let pack = readerActivePack
        let isPaperDark = effectiveIsDark
        let linked = followThemePaperColors ? pack.readerPaper.resolvedPaperHexPair(isDark: baseIsDark) : nil
        let topInset = CGFloat(min(max(36 + resolvedTopMargin, 36), 150))
        let bottomInset = CGFloat(min(max(28 + resolvedBottomMargin, 28), 104))
        let resolvedLetterSpacing = CGFloat(resolvedLetterSpacingVal)
        let eInkPaper = isEInkHighContrastPaperActive
        let resolvedLinkedBg: String? = eInkPaper
            ? (baseIsDark ? EyeCareSettingsStore.eInkDarkPaperHex : EyeCareSettingsStore.eInkLightPaperHex)
            : linked?.backgroundHex
        let resolvedLinkedText: String? = eInkPaper
            ? (baseIsDark ? EyeCareSettingsStore.eInkDarkInkHex : EyeCareSettingsStore.eInkLightInkHex)
            : linked?.textHex
        return ReaderTypographyConfig(
            fontFamily: resolvedFontFamily,
            customFontPostScriptName: resolvedCustomFontPS.isEmpty ? nil : resolvedCustomFontPS,
            fontSize: CGFloat(resolvedFontSize),
            lineSpacing: CGFloat(resolvedLineSpacing),
            paragraphSpacing: CGFloat(resolvedParagraphSpacing),
            horizontalMargin: CGFloat((resolvedLeftMargin + resolvedRightMargin) * 0.5),
            leftMargin: CGFloat(resolvedLeftMargin),
            rightMargin: CGFloat(resolvedRightMargin),
            verticalInsetTop: topInset,
            verticalInsetBottom: bottomInset,
            letterSpacing: resolvedLetterSpacing,
            firstLineIndentEnabled: resolvedIndent,
            textAlignment: resolvedAlignment,
            theme: theme,
            customBackgroundHex: theme == .custom ? customBackgroundHex : nil,
            customTextHex: theme == .custom ? customTextHex : nil,
            linkedBackgroundHex: resolvedLinkedBg,
            linkedTextHex: resolvedLinkedText,
            chapterTitleStyle: pack.chapterTitle,
            commentStyle: pack.commentStyle,
            headerFooterStyle: pack.headerFooter,
            chapterTitleCSS: pack.chapterTitleCSS,
            commentBubbleCSS: pack.commentBubbleCSS,
            godCommentCSS: pack.godCommentCSS,
            themeAccentHex: UIColor(ThemeManager.shared.compiledSnapshot(for: pack).appearance(for: isPaperDark ? .dark : .light).palette.accent).hexString,
            paperBackgroundImageFilename: eInkPaper ? nil : pack.readerPaper.resolvedBackgroundImageFilename(isDark: isPaperDark),
            paperBackgroundBlur: eInkPaper ? 0 : pack.readerPaper.backgroundBlur,
            paperBackgroundTileMode: eInkPaper ? false : pack.readerPaper.backgroundTileMode,
            paperBackgroundOverlayOpacity: pack.readerPaper.backgroundOverlayOpacity,
            paperTexture: eInkPaper ? .xuanPaper : pack.readerPaper.texture,
            paperTextureIntensity: eInkPaper ? 0.14 : pack.readerPaper.textureIntensity,
            dialogueColorHex: contextualTypesettingStore.resolvedDialogueColorHex(themePaper: pack.readerPaper),
            dialogueHighlightStyle: contextualTypesettingStore.resolvedDialogueStyle(themePaper: pack.readerPaper),
            dialogueBubbleStripQuotes: contextualTypesettingStore.resolvedStripQuotes(themePaper: pack.readerPaper),
            immersiveEffects: contextualTypesettingStore.resolvedImmersiveEffects(themePaper: pack.readerPaper),
            ttsHighlightStyle: pack.readerPaper.ttsHighlightStyle,
            ttsHighlightHex: pack.readerPaper.ttsHighlightHex,
            highlightRules: highlightRuleStore.enabledRules(forBookTitle: bookTitle),
            showFooterTimeAndBattery: showFooterTimeAndBattery,
            dualColumnInLandscape: landscapeDualColumnEnabled,
            bionicReadingEnabled: ReadingEnhancementStore.shared.bionicReadingEnabled,
            bionicStrength: ReadingEnhancementStore.shared.bionicStrength,
            verticalWritingEnabled: verticalWritingEnabled
        )
    }

    func currentTypographyPreset() -> ThemeTypographyPreset {
        ThemeTypographyPreset(
            fontFamily: fontFamily,
            customFontPostScriptName: customFontPostScriptName.isEmpty ? nil : customFontPostScriptName,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            paragraphSpacing: paragraphSpacing,
            horizontalMargin: (leftMargin + rightMargin) * 0.5,
            leftMargin: leftMargin,
            rightMargin: rightMargin,
            firstLineIndentEnabled: firstLineIndentEnabled,
            letterSpacing: letterSpacing,
            verticalMarginTop: topMargin,
            verticalMarginBottom: bottomMargin,
            textAlignment: textAlignment == .left ? .leading : .justified
        )
    }

    func applyTypographyPresetIfAllowed(_ preset: ThemeTypographyPreset?) {
        guard applyThemeTypographyOnSwitch, let preset else { return }
        applyTypographyPreset(preset)
    }

    func applyTypographyPreset(_ preset: ThemeTypographyPreset) {
        fontFamily = preset.fontFamily
        if let psName = preset.customFontPostScriptName,
           !psName.isEmpty,
           importedFonts.contains(where: { $0.postScriptName == psName }) {
            customFontPostScriptName = psName
        } else {
            customFontPostScriptName = ""
        }
        fontSize = min(max(preset.fontSize, 13), 32)
        lineSpacing = min(max(preset.lineSpacing, 4), 24)
        paragraphSpacing = min(max(preset.paragraphSpacing, 4), 32)
        leftMargin = min(max(preset.resolvedLeftMargin, 8), 60)
        rightMargin = min(max(preset.resolvedRightMargin, 8), 60)
        topMargin = min(max(preset.verticalMarginTop, 0), 100)
        bottomMargin = min(max(preset.verticalMarginBottom, 0), 60)
        letterSpacing = min(max(preset.letterSpacing, -1), 6)
        firstLineIndentEnabled = preset.firstLineIndentEnabled
        textAlignment = (preset.textAlignment == .leading) ? .left : .justified
    }
}
