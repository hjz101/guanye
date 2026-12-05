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
            let container = try ModelContainer(for: schema, configurations: [configuration])
            Self.invalidateLegacyProseCache(in: container)
            return container
        } catch {
            fatalError("无法初始化 SwiftData ModelContainer: \(error)")
        }
    }()

    /// One-time invalidation of chapter prose cached by the legacy HTML sanitizer, which dropped
    /// text outside leaf `<p>`/`<div>` blocks. Those chapters are re-fetched on next read.
    static func invalidateLegacyProseCache(
        in container: ModelContainer,
        defaults: UserDefaults = .standard,
        saveContext: (ModelContext) throws -> Void = { try $0.save() }
    ) {
        let key = "migration.proseSanitizer.v2"
        guard !defaults.bool(forKey: key) else { return }

        let context = ModelContext(container)
        guard let chapters = try? context.fetch(FetchDescriptor<Chapter>()) else { return }
        var cleared = 0
        for chapter in chapters where chapter.cachedContent != nil {
            guard chapter.book?.sourceType.isLegadoBacked == true else { continue }
            chapter.cachedContent = nil
            chapter.cachedCommentsJSON = nil
            cleared += 1
        }
        if cleared > 0 {
            do {
                try saveContext(context)
            } catch {
                return
            }
        }
        defaults.set(true, forKey: key)
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environment(settings)
                .environment(apiConfig)
                .environment(themeManager)
                .environment(ttsPlayer)
                .preferredColorScheme(themeManager.effectivePreferredColorScheme)
        }
        .modelContainer(sharedModelContainer)
    }
}
