import SQLite3
import SwiftData
import SwiftUI
import UIKit

enum SwiftDataStoreResolver {
    private static let trackedTables = [
        "ZBOOK",
        "ZBOOKSOURCERECORD",
        "ZREADINGSESSION",
        "ZLOCALREADERNOTE",
        "ZREPLACERULE",
        "ZBOOKMARK"
    ]

    static func defaultSandboxStoreURL(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL.applicationSupportDirectory
        return appSupport.appendingPathComponent("default.store")
    }

    static func defaultLegacyCandidateURLs(
        schema: Schema,
        sandboxURL: URL,
        fileManager: FileManager = .default,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> [URL] {
        var candidates: [URL] = []
        let automaticURL = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false).url
        candidates.append(automaticURL)

        var groupIDs = ["group.com.novelreader.app"]
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            groupIDs.append("group.\(bundleIdentifier)")
        }
        for groupID in groupIDs {
            if let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                candidates.append(
                    container
                        .appendingPathComponent("Library", isDirectory: true)
                        .appendingPathComponent("Application Support", isDirectory: true)
                        .appendingPathComponent("default.store")
                )
            }
        }

        let canonicalPath = sandboxURL.standardizedFileURL.path
        var seen = Set<String>([canonicalPath])
        return candidates.filter { url in
            let path = url.standardizedFileURL.path
            return seen.insert(path).inserted
        }
    }

    /// Pins SwiftData to App Sandbox (`Library/Application Support/default.store`) so re-signing
    /// with different App Group entitlements never silently switches to an empty database.
    /// If Sandbox is empty while an accessible App Group store has user data, copies it over safely.
    static func resolveCanonicalStoreURL(
        sandboxURL: URL,
        candidateLegacyURLs: [URL],
        fileManager: FileManager = .default
    ) -> URL {
        let parentDir = sandboxURL.deletingLastPathComponent()
        try? fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)

        if countUserRecords(at: sandboxURL, fileManager: fileManager) > 0 {
            return sandboxURL
        }

        var bestLegacy: (url: URL, count: Int)?
        for legacyURL in candidateLegacyURLs {
            guard legacyURL.standardizedFileURL.path != sandboxURL.standardizedFileURL.path else { continue }
            let count = countUserRecords(at: legacyURL, fileManager: fileManager)
            if count > 0, count > (bestLegacy?.count ?? 0) {
                bestLegacy = (legacyURL, count)
            }
        }

        guard let source = bestLegacy else {
            return sandboxURL
        }

        if migrateSQLiteStore(from: source.url, to: sandboxURL, fileManager: fileManager) {
            return sandboxURL
        }
        return source.url
    }

    static func countUserRecords(at storeURL: URL, fileManager: FileManager = .default) -> Int {
        guard fileManager.fileExists(atPath: storeURL.path) else { return 0 }
        var db: OpaquePointer?
        let openResult = sqlite3_open_v2(storeURL.path, &db, SQLITE_OPEN_READWRITE, nil)
        if openResult != SQLITE_OK {
            if db != nil { sqlite3_close(db); db = nil }
            guard sqlite3_open_v2(storeURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                if db != nil { sqlite3_close(db) }
                return 0
            }
        }
        defer { sqlite3_close(db) }

        var total = 0
        for table in trackedTables {
            var stmt: OpaquePointer?
            let sql = "SELECT COUNT(*) FROM \"\(table)\";"
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                if sqlite3_step(stmt) == SQLITE_ROW {
                    total += Int(sqlite3_column_int64(stmt, 0))
                }
            }
            sqlite3_finalize(stmt)
        }
        return total
    }

    private static func migrateSQLiteStore(
        from sourceURL: URL,
        to destinationURL: URL,
        fileManager: FileManager
    ) -> Bool {
        let stagingURL = destinationURL
            .deletingLastPathComponent()
            .appendingPathComponent("default.store.migrating")
        removeStoreSidecars(for: stagingURL, fileManager: fileManager)
        try? fileManager.removeItem(at: stagingURL)

        var srcDB: OpaquePointer?
        var dstDB: OpaquePointer?
        var openSrc = sqlite3_open_v2(sourceURL.path, &srcDB, SQLITE_OPEN_READWRITE, nil)
        if openSrc != SQLITE_OK {
            if srcDB != nil { sqlite3_close(srcDB); srcDB = nil }
            openSrc = sqlite3_open_v2(sourceURL.path, &srcDB, SQLITE_OPEN_READONLY, nil)
        }
        guard openSrc == SQLITE_OK, let srcDB else {
            if srcDB != nil { sqlite3_close(srcDB) }
            return false
        }
        defer { sqlite3_close(srcDB) }

        guard sqlite3_open_v2(
            stagingURL.path,
            &dstDB,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE,
            nil
        ) == SQLITE_OK, let dstDB else {
            if dstDB != nil { sqlite3_close(dstDB) }
            try? fileManager.removeItem(at: stagingURL)
            return false
        }

        let backupOK: Bool
        if let backup = sqlite3_backup_init(dstDB, "main", srcDB, "main") {
            let stepResult = sqlite3_backup_step(backup, -1)
            let finishResult = sqlite3_backup_finish(backup)
            backupOK = (stepResult == SQLITE_DONE) && (finishResult == SQLITE_OK)
        } else {
            backupOK = false
        }
        sqlite3_close(dstDB)

        guard backupOK, countUserRecords(at: stagingURL, fileManager: fileManager) > 0 else {
            removeStoreSidecars(for: stagingURL, fileManager: fileManager)
            try? fileManager.removeItem(at: stagingURL)
            return false
        }

        let backupEmptyURL = destinationURL
            .deletingLastPathComponent()
            .appendingPathComponent("default.store.empty-backup")
        if fileManager.fileExists(atPath: destinationURL.path) {
            try? fileManager.removeItem(at: backupEmptyURL)
            try? fileManager.moveItem(at: destinationURL, to: backupEmptyURL)
        }
        removeStoreSidecars(for: destinationURL, fileManager: fileManager)

        do {
            try fileManager.moveItem(at: stagingURL, to: destinationURL)
            removeStoreSidecars(for: stagingURL, fileManager: fileManager)
            return true
        } catch {
            if fileManager.fileExists(atPath: backupEmptyURL.path),
               !fileManager.fileExists(atPath: destinationURL.path) {
                try? fileManager.moveItem(at: backupEmptyURL, to: destinationURL)
            }
            removeStoreSidecars(for: stagingURL, fileManager: fileManager)
            try? fileManager.removeItem(at: stagingURL)
            return false
        }
    }

    private static func removeStoreSidecars(for storeURL: URL, fileManager: FileManager) {
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: storeURL.path + suffix)
            try? fileManager.removeItem(at: sidecar)
        }
    }
}

@MainActor
final class NovelReaderSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        for context in connectionOptions.urlContexts {
            ExternalURLRelay.shared.enqueue(context.url)
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            ExternalURLRelay.shared.enqueue(context.url)
        }
    }
}

@MainActor
final class NovelReaderAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        for context in options.urlContexts {
            ExternalURLRelay.shared.enqueue(context.url)
        }
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = NovelReaderSceneDelegate.self
        return config
    }
}

@main
struct NovelReaderApp: App {
    @UIApplicationDelegateAdaptor(NovelReaderAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = ReaderSettingsStore()
    @State private var apiConfig = CustomAPIConfigStore()
    @State private var themeManager = ThemeManager.shared
    @State private var globalFont = AppGlobalFontStore.shared
    @State private var eyeCare = EyeCareSettingsStore.shared
    @State private var ttsPlayer = TTSPlayer()

    init() {
        var priorityFonts: Set<String> = []
        if let activeReaderFont = UserDefaults.standard.string(forKey: "reader.customFontPSName"),
           !activeReaderFont.isEmpty {
            priorityFonts.insert(activeReaderFont)
        }
        if let activeGlobalFont = UserDefaults.standard.string(forKey: AppGlobalFontStore.Keys.customFontPSName),
           !activeGlobalFont.isEmpty {
            priorityFonts.insert(activeGlobalFont)
        }
        if let activeThemeFont = ThemeManager.shared.activePack.typographyPreset?.customFontPostScriptName,
           !activeThemeFont.isEmpty {
            priorityFonts.insert(activeThemeFont)
        }
        if let readerThemeFont = ThemeManager.shared.readerPack?.typographyPreset?.customFontPostScriptName,
           !readerThemeFont.isEmpty {
            priorityFonts.insert(readerThemeFont)
        }
        AppDiagnosticLog.shared.installRuntimeMonitors()
        CustomFontManager.registerStoredFontsForLaunch(priorityPostScriptNames: priorityFonts)
        BackgroundUpdateNotifier.shared.registerHandler(modelContainer: sharedModelContainer)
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
        let configuration: ModelConfiguration
        #if DEBUG
        if FeatureUITestFixture.enabled {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else {
            let sandboxURL = SwiftDataStoreResolver.defaultSandboxStoreURL()
            let legacyURLs = SwiftDataStoreResolver.defaultLegacyCandidateURLs(
                schema: schema,
                sandboxURL: sandboxURL
            )
            let resolvedURL = SwiftDataStoreResolver.resolveCanonicalStoreURL(
                sandboxURL: sandboxURL,
                candidateLegacyURLs: legacyURLs
            )
            configuration = ModelConfiguration(schema: schema, url: resolvedURL, cloudKitDatabase: .none)
        }
        #else
        let sandboxURL = SwiftDataStoreResolver.defaultSandboxStoreURL()
        let legacyURLs = SwiftDataStoreResolver.defaultLegacyCandidateURLs(
            schema: schema,
            sandboxURL: sandboxURL
        )
        let resolvedURL = SwiftDataStoreResolver.resolveCanonicalStoreURL(
            sandboxURL: sandboxURL,
            candidateLegacyURLs: legacyURLs
        )
        configuration = ModelConfiguration(schema: schema, url: resolvedURL, cloudKitDatabase: .none)
        #endif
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
                .fontDesign(globalFont.resolvedFontDesign)
                .environment(\.font, globalFont.resolvedEnvironmentFont)
                .environment(settings)
                .environment(apiConfig)
                .environment(themeManager)
                .environment(globalFont)
                .environment(eyeCare)
                .environment(ttsPlayer)
                .preferredColorScheme(themeManager.effectivePreferredColorScheme)
                .onOpenURL { url in
                    ExternalURLRelay.shared.enqueue(url)
                }
        }
        .modelContainer(sharedModelContainer)
        .commands {
            GuanyeIPadCommands(settings: settings, themeManager: themeManager)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            themeManager.setApplicationActive(phase == .active)
            let phaseLabel: String = switch phase {
            case .active: "active"
            case .inactive: "inactive"
            case .background: "background"
            @unknown default: "unknown"
            }
            AppDiagnosticLog.shared.recordScenePhase(
                phaseLabel,
                isActive: phase == .active,
                isBackground: phase == .background
            )
            if phase == .background {
                BackgroundUpdateNotifier.shared.scheduleNextRefresh()
            }
        }

        WindowGroup("独立阅读窗口", id: BookWindowReaderScene.windowID, for: UUID.self) { $bookID in
            BookWindowReaderScene(bookID: bookID)
                .eyeCareDisplay(eyeCare, surface: .global)
                .fontDesign(globalFont.resolvedFontDesign)
                .environment(\.font, globalFont.resolvedEnvironmentFont)
                .environment(settings)
                .environment(apiConfig)
                .environment(themeManager)
                .environment(globalFont)
                .environment(eyeCare)
                .environment(ttsPlayer)
                .preferredColorScheme(themeManager.effectivePreferredColorScheme)
        }
        .modelContainer(sharedModelContainer)
    }
}
