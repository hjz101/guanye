import CoreGraphics
import CoreText
import Foundation
import SwiftUI
import UIKit

extension ReaderSettingsStore {
    static func exportBackupSnapshot(from defaults: UserDefaults = .standard) -> ReaderSettingsBackupDTO {
        ReaderSettingsBackupDTO(
            appSkinRaw: defaults.string(forKey: Keys.appSkin),
            themeRaw: defaults.string(forKey: Keys.theme),
            customBackgroundHex: defaults.string(forKey: Keys.customBgHex),
            customTextHex: defaults.string(forKey: Keys.customTextHex),
            pageTurnModeRaw: defaults.string(forKey: Keys.pageTurnMode),
            fontFamilyRaw: defaults.string(forKey: Keys.fontFamily),
            customFontPostScriptName: defaults.string(forKey: Keys.customFontPSName),
            fontSize: defaults.object(forKey: Keys.fontSize) as? Double,
            lineSpacing: defaults.object(forKey: Keys.lineSpacing) as? Double,
            paragraphSpacing: defaults.object(forKey: Keys.paragraphSpacing) as? Double,
            topMargin: defaults.object(forKey: Keys.topMargin) as? Double,
            bottomMargin: defaults.object(forKey: Keys.bottomMargin) as? Double,
            leftMargin: defaults.object(forKey: Keys.leftMargin) as? Double,
            rightMargin: defaults.object(forKey: Keys.rightMargin) as? Double,
            letterSpacing: defaults.object(forKey: Keys.letterSpacing) as? Double,
            firstLineIndentEnabled: defaults.object(forKey: Keys.firstLineIndent) as? Bool,
            textAlignmentRaw: defaults.string(forKey: Keys.textAlignment),
            chineseScriptModeRaw: defaults.string(forKey: Keys.chineseScriptMode),
            shelfLayoutModeRaw: defaults.string(forKey: Keys.shelfLayoutMode),
            shelfProgressStyleRaw: defaults.string(forKey: Keys.shelfProgressStyle),
            shelfShowcaseFullscreen: defaults.object(forKey: Keys.shelfShowcaseFullscreen) as? Bool,
            shelfSortOrderRaw: defaults.string(forKey: Keys.shelfSortOrder),
            shelfPrecacheLatestChapter: defaults.object(forKey: Keys.shelfPrecacheLatestChapter) as? Bool,
            volumeKeyPagingEnabled: defaults.object(forKey: Keys.volumeKeyPaging) as? Bool,
            keepScreenAwake: defaults.object(forKey: Keys.keepScreenAwake) as? Bool,
            brightnessGestureEnabled: defaults.object(forKey: Keys.brightnessGesture) as? Bool,
            swipeUpToExitEnabled: defaults.object(forKey: Keys.swipeUpToExit) as? Bool,
            autoPageIntervalSeconds: defaults.object(forKey: Keys.autoPageInterval) as? Double,
            pageTurnSpeedScale: defaults.object(forKey: Keys.pageTurnSpeedScale) as? Double,
            pageTurnResponsiveness: defaults.object(forKey: Keys.pageTurnResponsiveness) as? Double,
            pageTurnAnimationIntensity: defaults.object(forKey: Keys.pageTurnAnimationIntensity) as? Double,
            showInlineComments: defaults.object(forKey: Keys.showInlineComments) as? Bool,
            tapPagingLayoutRaw: defaults.string(forKey: Keys.tapPagingLayout),
            mangaReadingModeRaw: defaults.string(forKey: Keys.mangaReadingMode),
            mangaDoublePageEnabled: defaults.object(forKey: Keys.mangaDoublePage) as? Bool,
            tapZonesData: defaults.data(forKey: Keys.tapZones),
            showFooterTimeAndBattery: defaults.object(forKey: Keys.showFooterTimeAndBattery) as? Bool,
            hideStatusBarWhileReading: defaults.object(forKey: Keys.hideStatusBarWhileReading) as? Bool,
            followThemePaperColors: defaults.object(forKey: Keys.followThemePaperColors) as? Bool,
            applyThemeTypographyOnSwitch: defaults.object(forKey: Keys.applyThemeTypographyOnSwitch) as? Bool,
            discoverSourceOrder: defaults.stringArray(forKey: Keys.discoverSourceOrder),
            discoverRefreshIntervalRaw: defaults.object(forKey: Keys.discoverRefreshInterval) as? Int,
            bookProfilesData: defaults.data(forKey: Keys.bookProfiles),
            landscapeDualColumnEnabled: defaults.object(forKey: Keys.landscapeDualColumn) as? Bool,
            verticalWritingEnabled: defaults.object(forKey: Keys.verticalWritingEnabled) as? Bool,
            verticalWritingStandardTapDirection: defaults.object(forKey: Keys.verticalWritingStandardTapDirection) as? Bool,
            autoSilentSourceFailover: defaults.object(forKey: Keys.autoSilentSourceFailover) as? Bool,
            globalFontPresetRaw: defaults.string(forKey: AppGlobalFontStore.Keys.preset),
            globalCustomFontPostScriptName: defaults.string(forKey: AppGlobalFontStore.Keys.customFontPSName),
            hiddenOptionalTabs: Array(
                MainTabView.RootTab.sanitizedHiddenOptionalRawValues(
                    defaults.stringArray(forKey: Keys.hiddenOptionalTabs) ?? []
                )
            ).sorted()
        )
    }

    static func applyBackupSnapshot(_ dto: ReaderSettingsBackupDTO, to defaults: UserDefaults = .standard) {
        if let v = dto.appSkinRaw { defaults.set(v, forKey: Keys.appSkin) }
        if let v = dto.themeRaw { defaults.set(v, forKey: Keys.theme) }
        if let v = dto.customBackgroundHex { defaults.set(v, forKey: Keys.customBgHex) }
        if let v = dto.customTextHex { defaults.set(v, forKey: Keys.customTextHex) }
        if let v = dto.pageTurnModeRaw { defaults.set(v, forKey: Keys.pageTurnMode) }
        if let v = dto.fontFamilyRaw { defaults.set(v, forKey: Keys.fontFamily) }
        if let v = dto.customFontPostScriptName { defaults.set(v, forKey: Keys.customFontPSName) }
        if let v = dto.fontSize { defaults.set(v, forKey: Keys.fontSize) }
        if let v = dto.lineSpacing { defaults.set(v, forKey: Keys.lineSpacing) }
        if let v = dto.paragraphSpacing { defaults.set(v, forKey: Keys.paragraphSpacing) }
        if let v = dto.topMargin { defaults.set(v, forKey: Keys.topMargin) }
        if let v = dto.bottomMargin { defaults.set(v, forKey: Keys.bottomMargin) }
        if let v = dto.leftMargin { defaults.set(v, forKey: Keys.leftMargin) }
        if let v = dto.rightMargin { defaults.set(v, forKey: Keys.rightMargin) }
        if let v = dto.letterSpacing { defaults.set(v, forKey: Keys.letterSpacing) }
        if let v = dto.firstLineIndentEnabled { defaults.set(v, forKey: Keys.firstLineIndent) }
        if let v = dto.textAlignmentRaw { defaults.set(v, forKey: Keys.textAlignment) }
        if let v = dto.chineseScriptModeRaw { defaults.set(v, forKey: Keys.chineseScriptMode) }
        if let v = dto.shelfLayoutModeRaw { defaults.set(v, forKey: Keys.shelfLayoutMode) }
        if let v = dto.shelfProgressStyleRaw { defaults.set(v, forKey: Keys.shelfProgressStyle) }
        if let v = dto.shelfShowcaseFullscreen { defaults.set(v, forKey: Keys.shelfShowcaseFullscreen) }
        if let v = dto.shelfSortOrderRaw { defaults.set(v, forKey: Keys.shelfSortOrder) }
        if let v = dto.shelfPrecacheLatestChapter { defaults.set(v, forKey: Keys.shelfPrecacheLatestChapter) }
        if let v = dto.volumeKeyPagingEnabled { defaults.set(v, forKey: Keys.volumeKeyPaging) }
        if let v = dto.keepScreenAwake { defaults.set(v, forKey: Keys.keepScreenAwake) }
        if let v = dto.brightnessGestureEnabled { defaults.set(v, forKey: Keys.brightnessGesture) }
        if let v = dto.swipeUpToExitEnabled { defaults.set(v, forKey: Keys.swipeUpToExit) }
        if let v = dto.autoPageIntervalSeconds { defaults.set(v, forKey: Keys.autoPageInterval) }
        if let v = dto.pageTurnSpeedScale { defaults.set(v, forKey: Keys.pageTurnSpeedScale) }
        if let v = dto.pageTurnResponsiveness { defaults.set(v, forKey: Keys.pageTurnResponsiveness) }
        if let v = dto.pageTurnAnimationIntensity { defaults.set(v, forKey: Keys.pageTurnAnimationIntensity) }
        if let v = dto.showInlineComments { defaults.set(v, forKey: Keys.showInlineComments) }
        if let v = dto.tapPagingLayoutRaw { defaults.set(v, forKey: Keys.tapPagingLayout) }
        if let v = dto.mangaReadingModeRaw { defaults.set(v, forKey: Keys.mangaReadingMode) }
        if let v = dto.mangaDoublePageEnabled { defaults.set(v, forKey: Keys.mangaDoublePage) }
        if let v = dto.tapZonesData { defaults.set(v, forKey: Keys.tapZones) }
        if let v = dto.showFooterTimeAndBattery { defaults.set(v, forKey: Keys.showFooterTimeAndBattery) }
        if let v = dto.hideStatusBarWhileReading { defaults.set(v, forKey: Keys.hideStatusBarWhileReading) }
        if let v = dto.followThemePaperColors { defaults.set(v, forKey: Keys.followThemePaperColors) }
        if let v = dto.applyThemeTypographyOnSwitch { defaults.set(v, forKey: Keys.applyThemeTypographyOnSwitch) }
        if let v = dto.discoverSourceOrder { defaults.set(v, forKey: Keys.discoverSourceOrder) }
        if let v = dto.discoverRefreshIntervalRaw { defaults.set(v, forKey: Keys.discoverRefreshInterval) }
        if let v = dto.bookProfilesData { defaults.set(v, forKey: Keys.bookProfiles) }
        if let v = dto.landscapeDualColumnEnabled { defaults.set(v, forKey: Keys.landscapeDualColumn) }
        if let v = dto.verticalWritingEnabled { defaults.set(v, forKey: Keys.verticalWritingEnabled) }
        if let v = dto.verticalWritingStandardTapDirection { defaults.set(v, forKey: Keys.verticalWritingStandardTapDirection) }
        if let v = dto.autoSilentSourceFailover { defaults.set(v, forKey: Keys.autoSilentSourceFailover) }
        if let v = dto.globalFontPresetRaw { defaults.set(v, forKey: AppGlobalFontStore.Keys.preset) }
        if let v = dto.globalCustomFontPostScriptName { defaults.set(v, forKey: AppGlobalFontStore.Keys.customFontPSName) }
        if let v = dto.hiddenOptionalTabs {
            let sanitized = MainTabView.RootTab.sanitizedHiddenOptionalRawValues(v)
            defaults.set(Array(sanitized).sorted(), forKey: Keys.hiddenOptionalTabs)
        }
    }

    func reloadSyncedPreferencesFromDefaults() {
        let storedPreload = defaults.object(forKey: Keys.chapterPreloadCount) as? Int
        let nextPreload = Self.clampedChapterPreloadCount(storedPreload ?? Self.defaultChapterPreloadCount)
        if chapterPreloadCount != nextPreload { chapterPreloadCount = nextPreload }

        let nextTab = defaults.object(forKey: Keys.tabBarFourPlusOneEnabled) as? Bool ?? true
        if tabBarFourPlusOneEnabled != nextTab { tabBarFourPlusOneEnabled = nextTab }

        let nextHiddenTabs = MainTabView.RootTab.sanitizedHiddenOptionalRawValues(
            defaults.stringArray(forKey: Keys.hiddenOptionalTabs) ?? []
        )
        if hiddenOptionalTabRawValues != nextHiddenTabs {
            hiddenOptionalTabRawValues = nextHiddenTabs
        }

        let nextDualCol = defaults.object(forKey: Keys.landscapeDualColumn) as? Bool ?? true
        if landscapeDualColumnEnabled != nextDualCol { landscapeDualColumnEnabled = nextDualCol }

        let nextDiscoverOrder = Self.deduplicatedSourceURLs(defaults.stringArray(forKey: Keys.discoverSourceOrder) ?? [])
        if discoverSourceOrder != nextDiscoverOrder { discoverSourceOrder = nextDiscoverOrder }

        if let raw = defaults.string(forKey: Keys.appSkin), let v = AppSkinKind(rawValue: raw), appSkin != v { appSkin = v }
        if let raw = defaults.string(forKey: Keys.theme), let v = ReaderTheme(rawValue: raw), theme != v { theme = v }
        if let v = defaults.string(forKey: Keys.customBgHex), customBackgroundHex != v { customBackgroundHex = v }
        if let v = defaults.string(forKey: Keys.customTextHex), customTextHex != v { customTextHex = v }
        if let raw = defaults.string(forKey: Keys.pageTurnMode), let v = PageTurnMode(rawValue: raw), globalPageTurnMode != v { globalPageTurnMode = v }
        if let raw = defaults.string(forKey: Keys.fontFamily), let v = ReaderFontFamily(rawValue: raw), globalFontFamily != v { globalFontFamily = v }
        if let v = defaults.string(forKey: Keys.customFontPSName), globalCustomFontPostScriptName != v { globalCustomFontPostScriptName = v }
        if let v = defaults.object(forKey: Keys.fontSize) as? Double, globalFontSize != v { globalFontSize = v }
        if let v = defaults.object(forKey: Keys.lineSpacing) as? Double, globalLineSpacing != v { globalLineSpacing = v }
        if let v = defaults.object(forKey: Keys.paragraphSpacing) as? Double, globalParagraphSpacing != v { globalParagraphSpacing = v }
        if let v = defaults.object(forKey: Keys.topMargin) as? Double, globalTopMargin != v { globalTopMargin = v }
        if let v = defaults.object(forKey: Keys.bottomMargin) as? Double, globalBottomMargin != v { globalBottomMargin = v }
        if let v = defaults.object(forKey: Keys.leftMargin) as? Double, globalLeftMargin != v { globalLeftMargin = v }
        if let v = defaults.object(forKey: Keys.rightMargin) as? Double, globalRightMargin != v { globalRightMargin = v }
        if let v = defaults.object(forKey: Keys.letterSpacing) as? Double, globalLetterSpacing != v { globalLetterSpacing = v }
        if let v = defaults.object(forKey: Keys.firstLineIndent) as? Bool, globalFirstLineIndentEnabled != v { globalFirstLineIndentEnabled = v }
        if let raw = defaults.string(forKey: Keys.textAlignment), let v = ReaderTextAlignment(rawValue: raw), globalTextAlignment != v { globalTextAlignment = v }
        if let raw = defaults.string(forKey: Keys.chineseScriptMode), let v = ChineseScriptMode(rawValue: raw), globalChineseScriptMode != v { globalChineseScriptMode = v }
        if let raw = defaults.string(forKey: Keys.shelfLayoutMode), let v = BookshelfLayoutMode(rawValue: raw), shelfLayoutMode != v { shelfLayoutMode = v }
        if let raw = defaults.string(forKey: Keys.shelfSortOrder), let v = ShelfSortOrder(rawValue: raw), shelfSortOrder != v { shelfSortOrder = v }
        if let v = defaults.object(forKey: Keys.shelfShowcaseFullscreen) as? Bool, shelfShowcaseFullscreen != v { shelfShowcaseFullscreen = v }
        if let v = defaults.object(forKey: Keys.shelfPrecacheLatestChapter) as? Bool, shelfPrecacheLatestChapter != v { shelfPrecacheLatestChapter = v }
        if let v = defaults.object(forKey: Keys.volumeKeyPaging) as? Bool, volumeKeyPagingEnabled != v { volumeKeyPagingEnabled = v }
        if let v = defaults.object(forKey: Keys.keepScreenAwake) as? Bool, keepScreenAwake != v { keepScreenAwake = v }
        if let v = defaults.object(forKey: Keys.brightnessGesture) as? Bool, brightnessGestureEnabled != v { brightnessGestureEnabled = v }
        if let v = defaults.object(forKey: Keys.swipeUpToExit) as? Bool, swipeUpToExitEnabled != v { swipeUpToExitEnabled = v }
        if let v = defaults.object(forKey: Keys.autoPageInterval) as? Double, autoPageIntervalSeconds != v { autoPageIntervalSeconds = v }
        if let v = defaults.object(forKey: Keys.showInlineComments) as? Bool, showInlineComments != v { showInlineComments = v }
        if let raw = defaults.string(forKey: Keys.tapPagingLayout), let v = TapPagingLayout(rawValue: raw), tapPagingLayout != v { tapPagingLayout = v }
        if let raw = defaults.string(forKey: Keys.mangaReadingMode), let v = MangaReadingMode(rawValue: raw), mangaReadingMode != v { mangaReadingMode = v }
        if let v = defaults.object(forKey: Keys.mangaDoublePage) as? Bool, mangaDoublePageEnabled != v { mangaDoublePageEnabled = v }
        if let data = defaults.data(forKey: Keys.tapZones),
           let decoded = try? JSONDecoder().decode(TapZoneConfiguration.self, from: data),
           tapZones != decoded { tapZones = decoded }
        if let v = defaults.object(forKey: Keys.verticalWritingEnabled) as? Bool, verticalWritingEnabled != v { verticalWritingEnabled = v }
        if let v = defaults.object(forKey: Keys.verticalWritingStandardTapDirection) as? Bool, verticalWritingStandardTapDirection != v { verticalWritingStandardTapDirection = v }
        if let v = defaults.object(forKey: Keys.autoSilentSourceFailover) as? Bool, autoSilentSourceFailover != v { autoSilentSourceFailover = v }

        let nextProgressStyle = BookshelfProgressStyle(
            rawValue: defaults.string(forKey: Keys.shelfProgressStyle) ?? ""
        ) ?? .glassRing
        if shelfProgressStyle != nextProgressStyle { shelfProgressStyle = nextProgressStyle }

        let nextTuning = PageTurnTuning(
            speedScale: (defaults.object(forKey: Keys.pageTurnSpeedScale) as? Double) ?? PageTurnTuning.default.speedScale,
            responsiveness: (defaults.object(forKey: Keys.pageTurnResponsiveness) as? Double) ?? PageTurnTuning.default.responsiveness,
            animationIntensity: (defaults.object(forKey: Keys.pageTurnAnimationIntensity) as? Double) ?? PageTurnTuning.default.animationIntensity
        )
        if pageTurnTuning != nextTuning { pageTurnTuning = nextTuning }

        if let profileData = defaults.data(forKey: Keys.bookProfiles),
           let decodedProfiles = try? JSONDecoder().decode([String: BookReadingProfile].self, from: profileData),
           bookProfiles != decodedProfiles {
            bookProfiles = decodedProfiles
        }
        AppGlobalFontStore.shared.reloadFromDefaults()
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
        let baseHeaderAllowance = max(22, pack.headerFooter.headerHeight + 8)
        let baseFooterAllowance = max(20, pack.headerFooter.footerHeight + 2)
        let topInset = CGFloat(min(max(baseHeaderAllowance + resolvedTopMargin, 22), 165))
        let bottomInset = CGFloat(min(max(baseFooterAllowance + resolvedBottomMargin, 20), 145))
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
            singleColumnWidthMode: readerSingleColumnWidthMode,
            bionicReadingEnabled: ReadingEnhancementStore.shared.bionicReadingEnabled,
            bionicStrength: ReadingEnhancementStore.shared.bionicStrength,
            verticalWritingEnabled: verticalWritingEnabled,
            panguSpacingEnabled: panguSpacingEnabled,
            punctuationCompressionEnabled: punctuationCompressionEnabled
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

    func applyTypographyPresetIfAllowed(_ preset: ThemeTypographyPreset?, includeFont: Bool = false) {
        guard applyThemeTypographyOnSwitch, let preset else { return }
        applyTypographyPreset(preset, includeFont: includeFont)
    }

    func applyTypographyPreset(
        _ preset: ThemeTypographyPreset,
        includeFont: Bool = true,
        clearCustomFontWhenPresetNil: Bool = false
    ) {
        if includeFont {
            fontFamily = preset.fontFamily
            if let psName = preset.customFontPostScriptName,
               !psName.isEmpty,
               importedFonts.contains(where: { $0.postScriptName == psName }) {
                customFontPostScriptName = psName
            } else if clearCustomFontWhenPresetNil {
                customFontPostScriptName = ""
            }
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
