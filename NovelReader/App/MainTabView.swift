import Observation
import SwiftData
import SwiftUI

/// Tracks whether any pushed secondary detail page is currently visible so the floating 3+1 tab dock
/// hides cleanly (preventing double bottom bars on pages with iOS 26 bottom `.searchable` bars).
@Observable
@MainActor
final class DockVisibilityStore {
    private var hiddenTokens: Set<UUID> = []

    var isHidden: Bool { !hiddenTokens.isEmpty }

    func hide(token: UUID) {
        hiddenTokens.insert(token)
    }

    func show(token: UUID) {
        hiddenTokens.remove(token)
    }
}

private struct HideMainDockModifier: ViewModifier {
    @Environment(DockVisibilityStore.self) private var dockVisibility: DockVisibilityStore?
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .tabBar)
            .onAppear {
                dockVisibility?.hide(token: token)
            }
            .onDisappear {
                dockVisibility?.show(token: token)
            }
    }
}

extension View {
    func hidesMainDock() -> some View {
        modifier(HideMainDockModifier())
    }
}

struct MainTabView: View {
    private enum RootTab: String, CaseIterable, Identifiable {
        case bookshelf
        case discover
        case settings
        case search

        var id: String { rawValue }

        var title: String {
            switch self {
            case .bookshelf: return "书架"
            case .discover: return "发现"
            case .settings: return "设置"
            case .search: return "搜索"
            }
        }

        var iconSlot: ThemeIconSlot {
            switch self {
            case .bookshelf: return .tabBookshelf
            case .discover: return .tabDiscover
            case .settings: return .tabSettings
            case .search: return .tabSearch
            }
        }
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer

    @State private var uiBridge = LegadoUIBridge.shared
    @State private var lockManager = AppLockManager()
    @State private var ingress = AppIngressCoordinator<ImportedLocalBook?>()
    @State private var pendingAudioReaderBook: Book?
    @State private var dockVisibility = DockVisibilityStore()
    @State private var selectedTab: RootTab = .bookshelf
    @State private var searchQuery = ""
    @State private var searchSubmitToken = UUID()
    @State private var showAudioPlayer = false
    @State private var audioReaderBook: Book?
    @State private var deepLinkMangaBook: Book?
    @State private var deepLinkVideoBook: Book?
    @State private var localSearchTarget: LocalSearchTarget?
    @State private var pendingLocalSearchTarget: LocalSearchTarget?

    /// A book opened from local-library search with its exact reading anchor.
    private struct LocalSearchTarget: Identifiable {
        let book: Book
        let readingTarget: LocalLibraryReadingTarget
        var id: String { "\(book.id.uuidString)-\(readingTarget.id)" }
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var privacyLocked: Bool {
        settings.appLockEnabled && (!lockManager.isInitialized || lockManager.isLocked || scenePhase != .active)
    }

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                Tab(value: RootTab.bookshelf) {
                    BookshelfView()
                } label: {
                    ThemeTabLabel(title: RootTab.bookshelf.title, slot: RootTab.bookshelf.iconSlot)
                }

                Tab(value: RootTab.discover) {
                    DiscoverView()
                } label: {
                    ThemeTabLabel(title: RootTab.discover.title, slot: RootTab.discover.iconSlot)
                }

                Tab(value: RootTab.settings) {
                    SettingsView()
                } label: {
                    ThemeTabLabel(title: RootTab.settings.title, slot: RootTab.settings.iconSlot)
                }

                Tab(value: RootTab.search, role: .search) {
                    SourceSearchView(
                        searchText: $searchQuery,
                        submitToken: searchSubmitToken,
                        onSubmitSearch: submitSearch,
                        onOpenLocalBook: { book, readingTarget in
                            selectedTab = .bookshelf
                            if ingress.isLocked { pendingLocalSearchTarget = LocalSearchTarget(book: book, readingTarget: readingTarget) }
                            else { localSearchTarget = LocalSearchTarget(book: book, readingTarget: readingTarget) }
                        }
                    )
                    .searchable(text: $searchQuery, prompt: "搜书名、作者或本地藏书")
                    .onSubmit(of: .search) {
                        submitSearch()
                    }
                } label: {
                    ThemeTabLabel(title: RootTab.search.title, slot: RootTab.search.iconSlot)
                }
            }
            .tabBarMinimizeBehavior(.onScrollDown)
            .modifier(OptionalTabMiniPlayerModifier(
                isEnabled: ttsPlayer.isActive && !dockVisibility.isHidden && selectedTab != .search,
                player: ttsPlayer,
                onExpand: { showAudioPlayer = true },
                onClose: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        ttsPlayer.stop()
                    }
                }
            ))
            .tint(palette.accent)
            .environment(dockVisibility)

            if privacyLocked {
                studyLockOverlay
                    .transition(.opacity)
                    .zIndex(100)
            }
        }
        .onAppear {
            themeManager.refreshScheduleTick()
            configurePrivacy(authenticate: true)
            OfflineDownloadManager.shared.configureProduction(modelContext: modelContext, apiSnapshot: { apiConfig.snapshot })
            syncOfflinePlaybackProtection()
        }
        .background {
            StudyPrivacyShield(locked: privacyLocked) { studyLockOverlay }
        }
        .environment(\.appPrivacyLocked, privacyLocked)
        .onChange(of: lockManager.isLocked) { _, _ in configurePrivacy() }
        .onChange(of: settings.appLockEnabled) { _, _ in configurePrivacy(authenticate: true) }
        .onChange(of: ttsPlayer.activeBook?.id) { _, _ in syncOfflinePlaybackProtection() }
        .onChange(of: ttsPlayer.isActive) { _, _ in syncOfflinePlaybackProtection() }
        .onChange(of: ttsPlayer.isAudioStreamMode) { _, _ in syncOfflinePlaybackProtection() }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                CredentialVault.shared.flush()
                lockManager.lockIfNeeded(enabled: settings.appLockEnabled)
                configurePrivacy()
                WebDAVAutoSyncCoordinator.shared.scheduleSilentSync(modelContext: modelContext, trigger: "切入后台")
            } else if newPhase == .active {
                themeManager.refreshScheduleTick()
                configurePrivacy(authenticate: true)
            } else {
                configurePrivacy()
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = uiBridge.toastMessage {
                Text(toast)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .liquidGlassSurface(palette, in: Capsule())
                    .padding(.horizontal, 24)
                    .padding(.bottom, 86)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: uiBridge.toastMessage)
        .sheet(item: $uiBridge.activeBrowserRequest) { req in
            LegadoWebViewSheet(request: req) { result in
                uiBridge.finishBrowser(requestID: req.id, result: result)
            }
        }
        .fullScreenCover(isPresented: $showAudioPlayer) {
            AudiobookPlayerView {
                let targetBook = ttsPlayer.activeBook
                showAudioPlayer = false
                if let targetBook {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        if ingress.isLocked { pendingAudioReaderBook = targetBook }
                        else { audioReaderBook = targetBook }
                    }
                }
            }
        }
        .fullScreenCover(item: $audioReaderBook) { book in
            ReaderView(book: book)
                .id(book.id)
                .environment(\.appPrivacyLocked, privacyLocked)
        }
        .fullScreenCover(item: $deepLinkMangaBook) { book in
            MangaReaderView(book: book)
                .environment(\.appPrivacyLocked, privacyLocked)
        }
        .fullScreenCover(item: $deepLinkVideoBook) { book in
            VideoPlayerView(book: book)
                .environment(\.appPrivacyLocked, privacyLocked)
        }
        .fullScreenCover(item: $localSearchTarget) { target in
            ReaderView(book: target.book, localSearchTarget: target.readingTarget)
                .id(target.id)
                .environment(\.appPrivacyLocked, privacyLocked)
        }
        .onOpenURL { url in
            ingress.receive(url, lockManager: lockManager, lockEnabled: settings.appLockEnabled, sceneActive: scenePhase == .active)
            configurePrivacy(authenticate: true)
        }
    }

    private func configurePrivacy(authenticate: Bool = false) {
        lockManager.initialize(enabled: settings.appLockEnabled)
        let locked = privacyLocked
        ttsPlayer.setPrivacyLocked(locked)
        OfflineDownloadManager.shared.setPrivacyLocked(locked)
        AppDiagnosticLog.shared.setPrivacyLocked(locked)
        ingress.setLocked(locked)
        if !locked {
            if let pending = pendingAudioReaderBook {
                pendingAudioReaderBook = nil
                audioReaderBook = pending
            }
            if let pending = pendingLocalSearchTarget {
                pendingLocalSearchTarget = nil
                localSearchTarget = pending
            }
            ingress.resume(
                prepare: { try await AppFileImport.prepare($0) },
                commit: { try commitIncomingFile($0, imported: $1) },
                navigate: handleDeepLinkURL,
                reportFailure: { uiBridge.showToast($0) }
            )
        } else if authenticate, lockManager.isLocked, scenePhase == .active {
            Task { await lockManager.authenticate() }
        }
    }

    private func syncOfflinePlaybackProtection() {
        OfflineDownloadManager.shared.activePlaybackBookID =
            ttsPlayer.isActive && (ttsPlayer.isAudioStreamMode || ttsPlayer.activeBook?.isAudioBook == true)
            ? ttsPlayer.activeBook?.id : nil
    }

    /// Handles `guanye://audio` and `guanye://open?bookId=<uuid>` deep links from WidgetKit & Live Activities.
    private func handleDeepLinkURL(_ url: URL) {
        let host = url.host?.lowercased() ?? ""
        if host == "audio" {
            if ttsPlayer.isActive {
                showAudioPlayer = true
            }
            return
        }
        if host == "appearance",
           let isDark = AppIntentRoute.appearanceIsDark(from: url) {
            // Theming is non-destructive but still obeys the app lock: locked sessions
            // must not change UI state behind the privacy shield.
            guard !ingress.isLocked else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                settings.theme = isDark ? .dark : .paper
            }
            return
        }
        if host == "open",
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let bookIDStr = components.queryItems?.first(where: { $0.name == "bookId" })?.value,
           let uuid = UUID(uuidString: bookIDStr) {
            let descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.id == uuid })
            if let book = try? modelContext.fetch(descriptor).first {
                selectedTab = .bookshelf
                if book.isAudioBook {
                    ttsPlayer.startAudioBook(
                        book: book,
                        modelContext: modelContext,
                        settings: settings,
                        apiConfig: apiConfig.snapshot
                    )
                    showAudioPlayer = true
                } else if book.isMangaBook {
                    deepLinkMangaBook = book
                } else if book.isVideoBook {
                    deepLinkVideoBook = book
                } else {
                    audioReaderBook = book
                }
            }
        }
    }

    /// Called only by AppIngressCoordinator after its post-await unlock check.
    private func commitIncomingFile(_ url: URL, imported: ImportedLocalBook?) throws {
        if let imported {
            try AppFileImport.commitBook(imported, originalURL: url, modelContext: modelContext)
            selectedTab = .bookshelf
            uiBridge.showToast("已导入《\(imported.title)》至书架")
            return
        }
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "json":
            let data = try SystemFilePicker.readFileData(from: url)
            if let decodedSources = try? LegadoBookSource.decodeSources(from: data), !decodedSources.isEmpty {
                let existing = (try? modelContext.fetch(FetchDescriptor<BookSourceRecord>())) ?? []
                var inserted = 0
                var updated = 0
                for src in decodedSources {
                    let rawJSON = src.toPrettyJSONString()
                    if let match = existing.first(where: { $0.sourceURL == src.bookSourceUrl }) {
                        match.name = src.bookSourceName
                        match.groupName = src.bookSourceGroup ?? ""
                        match.enabled = src.enabled
                        match.rawJSON = rawJSON
                        match.updatedAt = .now
                        updated += 1
                    } else {
                        modelContext.insert(BookSourceRecord(
                            sourceURL: src.bookSourceUrl,
                            name: src.bookSourceName,
                            groupName: src.bookSourceGroup ?? "",
                            enabled: src.enabled,
                            rawJSON: rawJSON
                        ))
                        inserted += 1
                    }
                }
                try modelContext.save()
                uiBridge.showToast("书源导入完成：新增 \(inserted) 条，更新 \(updated) 条")
            } else if let pack = try? themeManager.importPackArchive(from: url) {
                settings.appSkin = pack.baseSkin
                uiBridge.showToast("已导入并启用主题「\(pack.name)」")
            } else {
                uiBridge.showToast("无法识别 JSON 文件格式")
            }

        case "qtheme":
            let pack = try themeManager.importPackArchive(from: url)
            settings.appSkin = pack.baseSkin
            uiBridge.showToast("已导入并启用主题包「\(pack.name)」")

        case "ttf", "otf":
            let font = try CustomFontManager.importFont(from: url)
            settings.refreshImportedFonts()
            settings.customFontPostScriptName = font.postScriptName
            uiBridge.showToast("已导入并启用字体「\(font.displayName)」")

        default:
            uiBridge.showToast("暂不支持导入 .\(ext.isEmpty ? "未知" : ext) 文件")
        }
    }

    private func submitSearch() {
        searchSubmitToken = UUID()
    }

    // MARK: - Privacy Lock Overlay

    private var studyLockOverlay: some View {
        StudyAppLockView(manager: lockManager, palette: palette)
    }
}

private struct OptionalTabMiniPlayerModifier: ViewModifier {
    let isEnabled: Bool
    let player: TTSPlayer
    let onExpand: () -> Void
    let onClose: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: isEnabled) {
                TTSMiniPlayerBar(
                    player: player,
                    embeddedInTabAccessory: true,
                    onExpand: onExpand,
                    onClose: onClose
                )
            }
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                if isEnabled {
                    TTSMiniPlayerBar(
                        player: player,
                        onExpand: onExpand,
                        onClose: onClose
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
            }
        }
    }
}
