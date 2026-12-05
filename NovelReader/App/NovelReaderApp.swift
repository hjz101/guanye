import SwiftData
import SwiftUI

@main
struct NovelReaderApp: App {
    @State private var settings = ReaderSettingsStore()
    @State private var apiConfig = CustomAPIConfigStore()
    @State private var themeManager = ThemeManager.shared
    @State private var ttsPlayer = TTSPlayer()

    init() {
        CustomFontManager.registerAllStoredFonts()
    }

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Book.self,
            Chapter.self,
            Bookmark.self,
            BookSourceRecord.self,
            ReplaceRule.self,
            ReadingSession.self,
            LocalReaderNote.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            fatalError("无法初始化 SwiftData ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environment(settings)
                .environment(apiConfig)
                .environment(themeManager)
                .environment(ttsPlayer)
                .preferredColorScheme(themeManager.appearanceMode.preferredColorScheme)
        }
        .modelContainer(sharedModelContainer)
    }
}
