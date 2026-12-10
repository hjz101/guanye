import SwiftData
import SwiftUI

@main
struct NovelReaderApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = ReaderSettingsStore()
    @State private var apiConfig = CustomAPIConfigStore()
    @State private var themeManager = ThemeManager.shared
    @State private var eyeCare = EyeCareSettingsStore.shared
    @State private var ttsPlayer = TTSPlayer()

    init() {
        var priorityFonts: Set<String> = []
        if let activeReaderFont = UserDefaults.standard.string(forKey: "reader.customFontPSName"),
           !activeReaderFont.isEmpty {
            priorityFonts.insert(activeReaderFont)
        }
        if let activeThemeFont = ThemeManager.shared.activePack.typographyPreset?.customFontPostScriptName,
           !activeThemeFont.isEmpty {
            priorityFonts.insert(activeThemeFont)
        }
        if let readerThemeFont = ThemeManager.shared.readerPack?.typographyPreset?.customFontPostScriptName,
           !readerThemeFont.isEmpty {
            priorityFonts.insert(readerThemeFont)
        }
        CustomFontManager.registerStoredFontsForLaunch(priorityPostScriptNames: priorityFonts)
        #if DEBUG
        if FeatureUITestFixture.enabled {
            do { try FeatureUITestFixture.install(in: sharedModelContainer.mainContext) }
            catch { fatalError("UI fixture failed: \(error)") }
        }
        #endif
    }

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Book.self,
            Chapter.self,
            Bookmark.self,
            BookSourceRecord.self,
            ReplaceRule.self,
            ReadingSession.self,
            LocalReaderNote.self,
            PendingTXTRecovery.self,
            BookCharacterEntry.self
        ])
        var inMemory = false
        #if DEBUG
        inMemory = FeatureUITestFixture.enabled
        #endif
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("无法初始化 SwiftData ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .eyeCareDisplay(eyeCare, surface: .global)
                .environment(settings)
                .environment(apiConfig)
                .environment(themeManager)
                .environment(eyeCare)
                .environment(ttsPlayer)
                .preferredColorScheme(themeManager.effectivePreferredColorScheme)
        }
        .modelContainer(sharedModelContainer)
        .onChange(of: scenePhase, initial: true) { _, phase in
            themeManager.setApplicationActive(phase == .active)
        }
    }
}
