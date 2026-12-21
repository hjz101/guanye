import Foundation
import Testing
@testable import NovelReader

struct ThemeFontAndImportTests {

    @Test @MainActor
    func switchingThemeNeverResetsReadingFontFamilyOrCustomFont() {
        let suiteName = "test.theme.font.preserve.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = ReaderSettingsStore(defaults: defaults)
        settings.fontFamily = .kaiti
        settings.customFontPostScriptName = "MyCustomReadingFont-Regular"
        settings.applyThemeTypographyOnSwitch = true

        // Theme carries a different fontFamily and nil customFontPostScriptName
        let themePreset = ThemeTypographyPreset(
            fontFamily: .songti,
            customFontPostScriptName: nil,
            fontSize: 22,
            lineSpacing: 14,
            paragraphSpacing: 18
        )

        // Default theme-switch application must preserve reading font while updating layout
        settings.applyTypographyPresetIfAllowed(themePreset)
        #expect(settings.fontFamily == .kaiti)
        #expect(settings.customFontPostScriptName == "MyCustomReadingFont-Regular")
        #expect(abs(settings.fontSize - 22) < 0.01)
        #expect(abs(settings.lineSpacing - 14) < 0.01)

        // Even explicit applyTypographyPreset with empty customFontPostScriptName must not wipe user's custom font
        settings.applyTypographyPreset(themePreset, includeFont: true)
        #expect(settings.customFontPostScriptName == "MyCustomReadingFont-Regular")
    }

    @Test @MainActor
    func globalAppFontPersistsAndRemainsSeparateFromReadingFont() {
        let suiteName = "test.global.font.isolation.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalState = ThemeDisplayFontBridge.currentState
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            ThemeDisplayFontBridge.setGlobalOverride(
                preset: originalState.globalPreset,
                customPostScriptName: originalState.globalCustomPostScriptName
            )
        }

        let readerSettings = ReaderSettingsStore(defaults: defaults)
        readerSettings.fontFamily = .songti
        readerSettings.customFontPostScriptName = "ReaderOnlyFont-PS"

        let globalFont = AppGlobalFontStore(defaults: defaults)
        globalFont.selectPreset(.rounded)

        #expect(globalFont.preset == .rounded)
        #expect(globalFont.resolvedFontDesign == .rounded)
        #expect(ThemeDisplayFontBridge.currentState.globalPreset == .rounded)
        // Reader font must remain untouched
        #expect(readerSettings.fontFamily == .songti)
        #expect(readerSettings.customFontPostScriptName == "ReaderOnlyFont-PS")

        // Changing reader font must not alter global font
        readerSettings.fontFamily = .pingfang
        readerSettings.customFontPostScriptName = "AnotherReaderFont-PS"
        #expect(globalFont.preset == .rounded)
        #expect(globalFont.customFontPostScriptName.isEmpty)

        // Reloading AppGlobalFontStore from same defaults restores preset
        let reloadedGlobal = AppGlobalFontStore(defaults: defaults)
        #expect(reloadedGlobal.preset == .rounded)

        // WebDAV backup snapshot round-trip preserves global font settings
        let snapshot = ReaderSettingsStore.exportBackupSnapshot(from: defaults)
        #expect(snapshot.globalFontPresetRaw == AppGlobalFontPreset.rounded.rawValue)

        let restoreSuite = "test.global.font.restore.\(UUID().uuidString)"
        let restoreDefaults = UserDefaults(suiteName: restoreSuite)!
        defer { restoreDefaults.removePersistentDomain(forName: restoreSuite) }
        ReaderSettingsStore.applyBackupSnapshot(snapshot, to: restoreDefaults)
        let restoredGlobal = AppGlobalFontStore(defaults: restoreDefaults)
        #expect(restoredGlobal.preset == .rounded)
    }

    @Test @MainActor
    func stagedImportSupportsImportOnlyWithoutActivatingTheme() throws {
        let suiteName = "test.theme.import.only.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThemeImportOnly-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let manager = ThemeManager(defaults: defaults, storageDirectory: tempDir)
        let originalActiveID = manager.activePackID
        let originalReaderID = manager.readerPackID

        let exportedJSON = try manager.exportPackJSON(ThemePack.builtInPacks[1])
        let baseStaged = try manager.stageImportPackJSON(exportedJSON)

        let bundledFont = ImportedFont(
            displayName: "测试墨韵体",
            postScriptName: "TestMoyun-Regular",
            fileName: "TestMoyun.ttf"
        )
        let staged = ThemeManager.StagedThemeImport(
            pack: baseStaged.pack,
            extrasSummaryText: "字体（测试墨韵体）",
            importedFontNames: [bundledFont.displayName],
            importedFonts: [bundledFont],
            sourceLabel: ".qtheme 主题包"
        )

        // Commit with activateGlobal: false ("仅导入")
        let imported = try manager.commitStagedImport(
            staged,
            customName: "静夜墨韵（收藏）",
            activateGlobal: false
        )

        #expect(manager.customPacks.contains(where: { $0.id == imported.id && $0.name == "静夜墨韵（收藏）" }))
        #expect(manager.activePackID == originalActiveID)
        #expect(manager.readerPackID == originalReaderID)
        #expect(staged.importedFonts.first?.postScriptName == "TestMoyun-Regular")
    }

    @Test @MainActor
    func bundledFontCanBeAppliedIndependentlyToReaderOrGlobalFont() {
        let suiteName = "test.theme.bundled.font.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalState = ThemeDisplayFontBridge.currentState
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            ThemeDisplayFontBridge.setGlobalOverride(
                preset: originalState.globalPreset,
                customPostScriptName: originalState.globalCustomPostScriptName
            )
        }

        let settings = ReaderSettingsStore(defaults: defaults)
        let globalFont = AppGlobalFontStore(defaults: defaults)

        // Apply bundled font to reader only
        let optionsReaderOnly = ThemeImportCommitOptions(
            customName: "墨韵主题",
            applyThemeNow: false,
            applyFontToReaderPSName: "BundledThemeFont-Regular",
            applyFontToGlobalPSName: nil
        )
        if let readerPS = optionsReaderOnly.applyFontToReaderPSName {
            settings.customFontPostScriptName = readerPS
        }
        #expect(settings.customFontPostScriptName == "BundledThemeFont-Regular")
        #expect(globalFont.preset == .followTheme)

        // Apply bundled font to global UI font independently
        let optionsGlobalOnly = ThemeImportCommitOptions(
            customName: "墨韵主题",
            applyThemeNow: true,
            applyFontToReaderPSName: nil,
            applyFontToGlobalPSName: "BundledGlobalFont-Medium"
        )
        if let globalPS = optionsGlobalOnly.applyFontToGlobalPSName {
            globalFont.selectCustomFont(postScriptName: globalPS)
        }
        #expect(globalFont.preset == .custom)
        #expect(globalFont.customFontPostScriptName == "BundledGlobalFont-Medium")
        // Reader font remains on its own independent choice
        #expect(settings.customFontPostScriptName == "BundledThemeFont-Regular")
    }
}
