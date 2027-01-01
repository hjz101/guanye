import CoreSpotlight
import Observation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Tracks whether any pushed secondary detail page is currently visible and manages
/// scroll- & gesture-driven collapse/expand morphing for the floating 3+1 / 4+1 Liquid Glass dock.
@Observable
@MainActor
final class DockVisibilityStore {
    private var hiddenTokens: [MainTabView.RootTab: Set<UUID>] = [:]
    @ObservationIgnored private var lastScrollOffsetY: CGFloat = 0

    var isHidden: Bool { !hiddenTokens.values.allSatisfy(\.isEmpty) }
    var isDockCollapsed: Bool = false

    func isHidden(for tab: MainTabView.RootTab) -> Bool {
        !(hiddenTokens[tab]?.isEmpty ?? true)
    }

    func hide(token: UUID, in tab: MainTabView.RootTab) {
        hiddenTokens[tab, default: []].insert(token)
    }

    func show(token: UUID, in tab: MainTabView.RootTab) {
        hiddenTokens[tab]?.remove(token)
    }

    func setCollapsed(_ collapsed: Bool) {
        guard isDockCollapsed != collapsed else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            isDockCollapsed = collapsed
        }
    }

    func resetScroll() {
        lastScrollOffsetY = 0
        if isDockCollapsed {
            setCollapsed(false)
        }
    }

    func handleScrollOffset(_ offsetY: CGFloat) {
        guard !isHidden else { return }
        if offsetY <= 12 {
            lastScrollOffsetY = offsetY
            if isDockCollapsed { setCollapsed(false) }
            return
        }
        let delta = offsetY - lastScrollOffsetY
        if delta > 24 && offsetY > 36 {
            lastScrollOffsetY = offsetY
            if !isDockCollapsed { setCollapsed(true) }
        } else if delta < -18 {
            lastScrollOffsetY = offsetY
            if isDockCollapsed { setCollapsed(false) }
        }
    }
}

private struct HideMainDockModifier: ViewModifier {
    @Environment(DockVisibilityStore.self) private var dockVisibility: DockVisibilityStore?
    @Environment(\.dockOwnerTab) private var ownerTab: MainTabView.RootTab?
    @State private var token = UUID()
    let active: Bool

    func body(content: Content) -> some View {
        content
            .onAppear {
                if active, let ownerTab { dockVisibility?.hide(token: token, in: ownerTab) }
            }
            .onDisappear {
                // Always release: `active` may have flipped while the view was being torn down.
                if let ownerTab { dockVisibility?.show(token: token, in: ownerTab) }
            }
            .onChange(of: active) { _, newValue in
                guard let ownerTab else { return }
                if newValue { dockVisibility?.hide(token: token, in: ownerTab) }
                else { dockVisibility?.show(token: token, in: ownerTab) }
            }
    }
}

struct TabTransitionState: Equatable, Sendable {
    var activeTab: MainTabView.RootTab = .bookshelf
    var token: Int = 0
    /// `+1` enters from right (moving right across tabs), `-1` enters from left, `0` rises vertically (search).
    var horizontalDirection: CGFloat = 0
}

private struct TabTransitionStateKey: EnvironmentKey {
    static let defaultValue = TabTransitionState()
}

private struct DockOwnerTabKey: EnvironmentKey {
    static let defaultValue: MainTabView.RootTab? = nil
}

extension EnvironmentValues {
    var dockOwnerTab: MainTabView.RootTab? {
        get { self[DockOwnerTabKey.self] }
        set { self[DockOwnerTabKey.self] = newValue }
    }

    var tabTransitionState: TabTransitionState {
        get { self[TabTransitionStateKey.self] }
        set { self[TabTransitionStateKey.self] = newValue }
    }
}

private struct TrackDockScrollCollapseModifier: ViewModifier {
    @Environment(DockVisibilityStore.self) private var dockVisibility: DockVisibilityStore?

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Int.self) { geo in
                Int(((geo.contentOffset.y + geo.contentInsets.top) / 8.0).rounded())
            } action: { _, quantized in
                dockVisibility?.handleScrollOffset(CGFloat(quantized) * 8.0)
            }
    }
}

extension View {
    func hidesMainDock(when active: Bool = true) -> some View {
        modifier(HideMainDockModifier(active: active))
    }

    func trackDockScrollCollapse() -> some View {
        modifier(TrackDockScrollCollapseModifier())
    }

    func tabForegroundEntrance(for tab: MainTabView.RootTab, enabled: Bool = true) -> some View {
        // Instant frame-0 tab swap (matching native iOS TabView): avoid delayed Task settle
        // and full-screen offset/opacity offscreen compositing over wallpaper + Liquid Glass.
        self
    }
}

struct MainTabView: View {
    enum RootTab: String, CaseIterable, Identifiable, Sendable {
        case bookshelf
        case discover
        case aiCompanion
        case journal
        case settings
        case search

        nonisolated var id: String { rawValue }

        nonisolated var title: String {
            switch self {
            case .bookshelf: return "书架"
            case .discover: return "发现"
            case .aiCompanion: return "伴读"
            case .journal: return "手账"
            case .settings: return "设置"
            case .search: return "搜索"
            }
        }

        nonisolated var iconSlot: ThemeIconSlot {
            switch self {
            case .bookshelf: return .tabBookshelf
            case .discover: return .tabDiscover
            case .aiCompanion: return .tabAICompanion
            case .journal: return .tabJournal
            case .settings: return .tabSettings
            case .search: return .tabSearch
            }
        }

        nonisolated static let optionalToggleableTabs: [RootTab] = [
            .discover,
            .aiCompanion,
            .journal
        ]

        nonisolated static let optionalToggleableRawValues: Set<String> = Set(
            optionalToggleableTabs.map(\.rawValue)
        )

        /// Only Discover, AI Companion, and Journal can be hidden; Bookshelf, Settings, and Search are permanently pinned.
        nonisolated var isCustomizableVisibility: Bool {
            Self.optionalToggleableRawValues.contains(rawValue)
        }

        nonisolated static func sanitizedHiddenOptionalRawValues<S: Sequence>(
            _ rawValues: S
        ) -> Set<String> where S.Element == String {
            var sanitized = Set<String>()
            for raw in rawValues where optionalToggleableRawValues.contains(raw) {
                sanitized.insert(raw)
            }
            return sanitized
        }

        nonisolated static func primaryTabs(hiddenOptionalTabs: Set<String> = []) -> [RootTab] {
            let sanitized = sanitizedHiddenOptionalRawValues(hiddenOptionalTabs)
            var tabs: [RootTab] = [.bookshelf]
            for tab in optionalToggleableTabs where !sanitized.contains(tab.rawValue) {
                tabs.append(tab)
            }
            tabs.append(.settings)
            return tabs
        }

        nonisolated var primaryOrderIndex: Int? {
            switch self {
            case .bookshelf: return 0
            case .discover: return 1
            case .aiCompanion: return 2
            case .journal: return 3
            case .settings: return 4
            case .search: return nil
            }
        }
    }

    nonisolated static func reconcileTabStateOnVisibilityChange(
        selectedTab: RootTab,
        lastPrimaryTab: RootTab,
        visitedTabs: Set<RootTab>,
        visiblePrimaryTabs: [RootTab]
    ) -> (selectedTab: RootTab, lastPrimaryTab: RootTab, visitedTabs: Set<RootTab>) {
        let visibleSet = Set(visiblePrimaryTabs)
        let allowedMounted = visibleSet.union([.search])
        let nextLastPrimary: RootTab = visibleSet.contains(lastPrimaryTab) ? lastPrimaryTab : .bookshelf
        let nextSelected: RootTab = (selectedTab == .search || visibleSet.contains(selectedTab)) ? selectedTab : .bookshelf
        var nextVisited = visitedTabs.intersection(allowedMounted)
        nextVisited.insert(.bookshelf)
        nextVisited.insert(nextSelected)
        return (nextSelected, nextLastPrimary, nextVisited)
    }

    nonisolated static func transitionDirection(from oldTab: RootTab, to newTab: RootTab) -> CGFloat {
        guard let oldIndex = oldTab.primaryOrderIndex,
              let newIndex = newTab.primaryOrderIndex,
              oldIndex != newIndex else {
            return 0
        }
        return newIndex > oldIndex ? 1 : -1
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer

    @Environment(AppLockManager.self) private var injectedLockManager: AppLockManager?
    private var lockManager: AppLockManager { injectedLockManager ?? .shared }
    @State private var uiBridge = LegadoUIBridge.shared
    @State private var urlRelay = ExternalURLRelay.shared
    @State private var importFeedback = ExternalImportFeedbackStore.shared
    @State private var launchAnimationStore = LaunchAnimationStore.shared
    @State private var activeLaunchAnimation: LaunchAnimationItem?
    @State private var didPlayColdLaunch = false
    @State private var isMainContentMounted = true
    @State private var lastBackgroundDate: Date?
    @State private var ingress = AppIngressCoordinator<PreparedExternalImport>()
    @State private var pendingAudioReaderBook: Book?
    @State private var dockVisibility = DockVisibilityStore()
    @State private var selectedTab: RootTab = .bookshelf
    @State private var lastPrimaryTab: RootTab = .bookshelf
    @State private var visitedTabs: Set<RootTab> = [.bookshelf]
    @State private var tabArrivalTokens: [RootTab: Int] = [:]
    @State private var tabArrivalDirection: [RootTab: CGFloat] = [:]
    @State private var externalSearchKeyword = ""
    @State private var searchSubmitToken = UUID()
    @State private var searchFocusToken = UUID()
    @Namespace private var dockNamespace
    @State private var showAudioPlayer = false
    @State private var audioReaderBook: Book?
    @State private var deepLinkMangaBook: Book?
    @State private var deepLinkVideoBook: Book?
    @State private var localSearchTarget: LocalSearchTarget?
    @State private var pendingLocalSearchTarget: LocalSearchTarget?
    @State private var webArticleImportURL: String?
    @State private var showDeepLinkNotesHub = false
    @State private var deepLinkBooklistID: String? = nil
    @State private var showDeepLinkVocabulary = false
    @State private var deepLinkThemeInstall: AppIntentRoute.ThemeInstallRequest?
    @State private var bridgedLoginSource: LegadoBookSource?
    @State private var windowWidth: CGFloat = 390
    @State private var isFileDropTargeted = false
    @State private var lastInboxSweepUptime: TimeInterval = 0

    private var isWideNavigationChrome: Bool {
        AdaptiveLayoutMetrics.isWideSplitEligible(width: windowWidth)
    }

    private var effectiveIPadNavigationStyle: IPadNavigationStyle {
        isWideNavigationChrome ? settings.ipadNavigationStyle : .bottomCapsule
    }

    init() {
        let store = LaunchAnimationStore.shared
        let skipForUITest: Bool = {
            #if DEBUG
            return FeatureUITestFixture.enabled
            #else
            return false
            #endif
        }()
        let appLockEnabled = UserDefaults.standard.bool(forKey: "security.appLockEnabled")
        if !skipForUITest && store.isEnabled {
            _isMainContentMounted = State(initialValue: false)
            if !appLockEnabled {
                let initialScheme: ColorScheme = {
                    switch ThemeManager.shared.appearanceMode {
                    case .dark: return .dark
                    case .light: return .light
                    case .system:
                        return UITraitCollection.current.userInterfaceStyle == .dark ? .dark : .light
                    }
                }()
                let packID = ThemeManager.shared.effectivePack(for: initialScheme).id
                _activeLaunchAnimation = State(initialValue: store.resolvedAnimation(forThemePackID: packID))
                _didPlayColdLaunch = State(initialValue: true)
            }
        }
    }

    /// A book opened from local-library search with its exact reading anchor.
    private struct LocalSearchTarget: Identifiable {
        let book: Book
        let readingTarget: LocalLibraryReadingTarget
        var id: String { "\(book.id.uuidString)-\(readingTarget.id)" }
    }

    private struct BridgedLoginPresentation: Identifiable {
        let source: LegadoBookSource
        var id: String { source.bookSourceUrl }
    }

    private var activePaletteTabKey: String {
        ((selectedTab == .search) ? lastPrimaryTab : selectedTab).rawValue
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme, forTabKey: activePaletteTabKey)
    }

    private var privacyLocked: Bool {
        settings.appLockEnabled && (!lockManager.isInitialized || lockManager.isLocked || scenePhase != .active)
    }

    var body: some View {
        // Stack guard: keeps MainTabView.Body < 8 KB for iOS 1 MB main-thread stack (SwiftUIStackSafetyTests).
        AnyView(mainLayeredStage)
            .sheet(item: $uiBridge.activeBrowserRequest) { req in
                LegadoWebViewSheet(request: req) { result in
                    uiBridge.finishBrowser(requestID: req.id, result: result)
                }
            }
            .sheet(item: $uiBridge.activeVerificationRequest) { req in
                LegadoVerificationCodeSheet(request: req, palette: palette) { code in
                    uiBridge.finishVerification(requestID: req.id, code: code)
                }
            }
            .sheet(item: Binding(
                get: { bridgedLoginSource.map { BridgedLoginPresentation(source: $0) } },
                set: { if $0 == nil { bridgedLoginSource = nil } }
            )) { item in
                NavigationStack {
                    BookSourceLoginView(source: item.source)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("完成") { bridgedLoginSource = nil }
                            }
                        }
                }
            }
            .onChange(of: uiBridge.pendingSearchRequest) { _, req in
                guard let req else { return }
                uiBridge.pendingSearchRequest = nil
                externalSearchKeyword = req.keyword
                selectedTab = .search
                visitedTabs.insert(.search)
                if req.keyword.isEmpty {
                    searchFocusToken = UUID()
                } else {
                    searchSubmitToken = UUID()
                }
            }
            .onChange(of: uiBridge.pendingLoginRequest) { _, req in
                guard let req else { return }
                uiBridge.pendingLoginRequest = nil
                let targetKey = req.sourceKey
                let descriptor = FetchDescriptor<BookSourceRecord>(
                    predicate: #Predicate { $0.sourceURL == targetKey }
                )
                if let record = try? modelContext.fetch(descriptor).first,
                   let parsed = record.parsedSource {
                    bridgedLoginSource = parsed
                }
            }
            .fullScreenCover(isPresented: $showAudioPlayer, onDismiss: {
                if let targetBook = pendingAudioReaderBook {
                    pendingAudioReaderBook = nil
                    if !ingress.isLocked {
                        audioReaderBook = targetBook
                    }
                }
            }) {
                AudiobookPlayerView {
                    pendingAudioReaderBook = ttsPlayer.activeBook
                    showAudioPlayer = false
                }
                .navigationTransition(.zoom(sourceID: "mini-audio-player", in: dockNamespace))
            }
            .fullScreenCover(item: $audioReaderBook) { book in
                ReaderView(book: book, onRequestClose: {
                    if UIAccessibility.isReduceMotionEnabled {
                        audioReaderBook = nil
                    } else {
                        BookTransitionOverlayStore.shared.startClosing(
                            book: book,
                            zoomSourceID: "hero-\(book.id)",
                            isManga: false,
                            to3DSpine: settings.shelfLayoutMode == .spine3D
                        ) {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) { audioReaderBook = nil }
                        }
                    }
                })
                    .id(book.id)
                    .environment(\.appPrivacyLocked, privacyLocked)
            }
            .fullScreenCover(item: $deepLinkMangaBook) { book in
                MangaReaderView(book: book, onRequestClose: {
                    if UIAccessibility.isReduceMotionEnabled {
                        deepLinkMangaBook = nil
                    } else {
                        BookTransitionOverlayStore.shared.startClosing(
                            book: book,
                            zoomSourceID: "hero-\(book.id)",
                            isManga: true,
                            to3DSpine: settings.shelfLayoutMode == .spine3D
                        ) {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) { deepLinkMangaBook = nil }
                        }
                    }
                })
                    .environment(\.appPrivacyLocked, privacyLocked)
            }
            .fullScreenCover(item: $deepLinkVideoBook) { book in
                VideoPlayerView(book: book)
                    .environment(\.appPrivacyLocked, privacyLocked)
            }
            .fullScreenCover(item: $localSearchTarget) { target in
                ReaderView(book: target.book, localSearchTarget: target.readingTarget, onRequestClose: {
                    if UIAccessibility.isReduceMotionEnabled {
                        localSearchTarget = nil
                    } else {
                        BookTransitionOverlayStore.shared.startClosing(
                            book: target.book,
                            zoomSourceID: "hero-\(target.book.id)",
                            isManga: false,
                            to3DSpine: settings.shelfLayoutMode == .spine3D
                        ) {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) { localSearchTarget = nil }
                        }
                    }
                })
                    .id(target.id)
                    .environment(\.appPrivacyLocked, privacyLocked)
            }
            .sheet(isPresented: Binding(
                get: { webArticleImportURL != nil },
                set: { if !$0 { webArticleImportURL = nil } }
            )) {
                if let urlStr = webArticleImportURL {
                    WebArticleImportSheet(initialURL: urlStr) { importedBook in
                        audioReaderBook = importedBook
                    }
                }
            }
            .sheet(isPresented: $showDeepLinkNotesHub) {
                NavigationStack {
                    ReadingNotesLibraryView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("完成") { showDeepLinkNotesHub = false }
                            }
                        }
                }
            }
            .sheet(isPresented: $showDeepLinkVocabulary) {
                VocabularySheet(initialText: "", contextSentence: "", bookTitle: "")
            }
            .sheet(item: $deepLinkThemeInstall) { req in
                NavigationStack {
                    ThemeOnlineStoreView(
                        initialCatalogURL: req.catalogURL,
                        initialThemeID: req.themeID,
                        isPresentedAsSheet: true
                    )
                }
            }
            .sheet(isPresented: Binding(
                get: { deepLinkBooklistID != nil },
                set: { if !$0 { deepLinkBooklistID = nil } }
            )) {
                if let listID = deepLinkBooklistID {
                    NavigationStack {
                        BooklistPlazaView(initialBooklistID: listID)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("完成") { deepLinkBooklistID = nil }
                                }
                            }
                    }
                }
            }
            .onChange(of: urlRelay.revision, initial: true) { _, _ in
                drainExternalURLRelay()
            }
            .onReceive(NotificationCenter.default.publisher(for: ExternalURLRelay.didEnqueueNotification)) { _ in
                drainExternalURLRelay()
            }
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                guard let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                      let routeURL = SpotlightIndexService.deepLinkURL(forSpotlightIdentifier: identifier) else {
                    return
                }
                handleIncomingURL(routeURL)
            }
            .onReceive(NotificationCenter.default.publisher(for: AppIntentRouteRelay.didEnqueueRoute)) { _ in
                drainPendingAppIntentRoutes()
            }
            .onReceive(NotificationCenter.default.publisher(for: GuanyeControlActionBridge.didEnqueueNotification)) { _ in
                drainPendingAppIntentRoutes()
            }
            .onAppear {
                drainExternalURLRelay()
                drainPendingInboxFiles()
                drainPendingAppIntentRoutes()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    drainExternalURLRelay()
                    drainPendingInboxFiles()
                    drainPendingAppIntentRoutes()
                    importFeedback.refreshDismissTimerIfActive()
                    scheduleDelayedInboxSweep()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                drainExternalURLRelay()
                drainPendingInboxFiles()
                importFeedback.refreshDismissTimerIfActive()
            }
    }

    private func drainExternalURLRelay() {
        for entry in urlRelay.drainEntries() {
            handleIncomingURL(entry.url, access: entry.access)
        }
    }

    private func drainPendingInboxFiles() {
        let nowUptime = ProcessInfo.processInfo.systemUptime
        if (nowUptime - lastInboxSweepUptime) < 0.25 {
            return
        }
        lastInboxSweepUptime = nowUptime
        let pending = AppFileImport.pendingInboxFileURLs()
        if !pending.isEmpty {
            for url in pending {
                urlRelay.enqueue(url)
            }
            drainExternalURLRelay()
        }
        if !privacyLocked {
            ShareInboxCoordinator.shared.drainIfAvailable(modelContext: modelContext) { fileURL in
                urlRelay.enqueue(fileURL)
            }
            LocalBackupSnapshotService.shared.scheduleDailyAutoSnapshotIfNeeded(
                modelContext: modelContext,
                settings: settings,
                themeManager: themeManager
            )
        }
    }

    private func scheduleDelayedInboxSweep() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard scenePhase == .active else { return }
            drainPendingInboxFiles()
        }
    }

    private func drainPendingAppIntentRoutes() {
        for url in AppIntentRouteRelay.shared.drain() {
            handleIncomingURL(url)
        }
        if let controlURL = GuanyeControlActionBridge.consumePendingRoute() {
            handleIncomingURL(controlURL)
        }
    }

    private func handleIncomingURL(_ url: URL, access: ScopedIngressFile? = nil) {
        let scheme = url.scheme?.lowercased()
        if url.isFileURL || scheme == AppIntentRoute.scheme || scheme == "http" || scheme == "https" {
            isMainContentMounted = true
            activeLaunchAnimation = nil
            didPlayColdLaunch = true
            if url.isFileURL {
                AppDiagnosticLog.shared.info(.app, "收到外部文件导入：\(url.lastPathComponent)")
                if !settings.appLockEnabled || !privacyLocked {
                    ExternalImportFeedbackStore.shared.begin(fileName: url.lastPathComponent)
                }
            }
        }
        ingress.receive(url, access: access, lockManager: lockManager, lockEnabled: settings.appLockEnabled, sceneActive: scenePhase == .active)
        configurePrivacy(authenticate: true)
    }

    private var mainLayeredStage: some View {
        ZStack {
            if isMainContentMounted {
                AnyView(mountedTabsStage)
            } else {
                Color.clear.ignoresSafeArea()
            }

            BookTransitionOverlayHostView(
                palette: palette,
                paperBackground: settings.effectiveBackgroundColor,
                paperInk: settings.effectiveTextColor
            )
            .zIndex(90)

            if let splash = activeLaunchAnimation, !privacyLocked {
                LaunchAnimationOverlayView(
                    item: splash,
                    store: launchAnimationStore,
                    palette: palette,
                    duration: launchAnimationStore.durationSeconds,
                    allowSkip: launchAnimationStore.allowSkip,
                    muteVideo: launchAnimationStore.muteVideoAudio,
                    onWillFadeOut: {
                        isMainContentMounted = true
                    }
                ) {
                    isMainContentMounted = true
                    activeLaunchAnimation = nil
                }
                .transition(.identity)
                .zIndex(95)
            }

            if privacyLocked {
                studyLockOverlay
                    .transition(.opacity)
                    .zIndex(100)
            }
        }
        .animation(AppMotion.gentle, value: privacyLocked)
        .animation(AppMotion.gentle, value: themeManager.activePackID)
        .onAppear {
            themeManager.refreshScheduleTick()
            SceneAutomationStore.shared.applyIfNeeded(themeManager: themeManager, settings: settings)
            configurePrivacy(authenticate: true)
            triggerLaunchAnimationIfNeeded(isWarmResume: false)
            OfflineDownloadManager.shared.configureProduction(modelContext: modelContext, apiSnapshot: { apiConfig.snapshot })
            syncOfflinePlaybackProtection()
            BookshelfPreviewCoordinator.cleanupOrphanPreviewBooks(
                in: modelContext,
                excludingBookID: ttsPlayer.isActive ? ttsPlayer.activeBook?.id : nil,
                themeManager: themeManager
            )
        }
        .background {
            StudyPrivacyShield(locked: privacyLocked) { studyLockOverlay }
            ExternalImportBannerWindowBridge(status: importFeedback.status)
        }
        .environment(\.appPrivacyLocked, privacyLocked)
        .task(id: activeLaunchAnimation?.id) {
            if activeLaunchAnimation != nil {
                // Mount Bookshelf behind the opaque splash after frame 0 paints so fade-out is seamless.
                try? await Task.sleep(for: .milliseconds(240))
                if !isMainContentMounted {
                    isMainContentMounted = true
                }
            } else if !privacyLocked && !isMainContentMounted {
                isMainContentMounted = true
            }
        }
        .onChange(of: privacyLocked) { oldLocked, newLocked in
            if oldLocked && !newLocked {
                triggerLaunchAnimationIfNeeded(isWarmResume: false)
                if activeLaunchAnimation == nil && !isMainContentMounted {
                    isMainContentMounted = true
                }
            }
        }
        .onChange(of: lockManager.isLocked) { _, _ in configurePrivacy() }
        .onChange(of: settings.appLockEnabled) { _, _ in configurePrivacy(authenticate: true) }
        .onChange(of: ttsPlayer.activeBook?.id) { _, _ in syncOfflinePlaybackProtection() }
        .onChange(of: ttsPlayer.isActive) { _, _ in syncOfflinePlaybackProtection() }
        .onChange(of: ttsPlayer.isAudioStreamMode) { _, _ in syncOfflinePlaybackProtection() }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                lastBackgroundDate = Date()
                CredentialVault.shared.flush()
                let anyOtherActiveScene = UIApplication.shared.connectedScenes.contains {
                    $0.activationState == .foregroundActive
                }
                if !anyOtherActiveScene {
                    lockManager.lockIfNeeded(enabled: settings.appLockEnabled)
                }
                configurePrivacy()
                WebDAVAutoSyncCoordinator.shared.scheduleSilentSync(modelContext: modelContext, trigger: "切入后台")
            } else if newPhase == .active {
                themeManager.refreshScheduleTick()
                SceneAutomationStore.shared.applyIfNeeded(themeManager: themeManager, settings: settings)
                configurePrivacy(authenticate: true)
                triggerLaunchAnimationIfNeeded(isWarmResume: true)
                if CloudKitSyncService.shared.isEnabled {
                    Task { await CloudKitSyncService.shared.syncNow(modelContext: modelContext) }
                }
                WebDAVAutoSyncCoordinator.shared.scheduleForegroundResumeSync(modelContext: modelContext)
            } else {
                configurePrivacy()
                if lastBackgroundDate != nil {
                    triggerLaunchAnimationIfNeeded(isWarmResume: true)
                }
            }
        }
        .overlay(alignment: .top) {
            BackgroundBackupFloatingPillOverlay(palette: palette)
        }
        .overlay(alignment: .bottom) {
            if uiBridge.suppressToastOverlayCount == 0, let toast = uiBridge.toastMessage {
                let isMultiline = toast.contains("\n") || toast.count > 44
                let isTabular = toast.contains("┌") || toast.contains("├") || toast.contains("└") || toast.contains("│")
                if isMultiline {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("提示")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            Button {
                                uiBridge.dismissToast()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(palette.inkMuted)
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("关闭提示")
                        }
                        ScrollView([.vertical, .horizontal], showsIndicators: false) {
                            Text(toast)
                                .font(isTabular ? .caption.monospaced() : .footnote.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: isTabular, vertical: true)
                                .frame(maxWidth: isTabular ? nil : .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 240)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding(.horizontal, 18)
                    .padding(.bottom, 86)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .liquidGlassSurface(palette, in: Capsule())
                        .padding(.horizontal, 24)
                        .padding(.bottom, 86)
                        .onTapGesture { uiBridge.dismissToast() }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .zIndex(200)
        .animation(.easeInOut(duration: 0.2), value: uiBridge.toastMessage)
    }

    private var tabSelectionBinding: Binding<RootTab> {
        Binding(
            get: { selectedTab },
            set: { selectTab($0) }
        )
    }

    private func selectTab(_ newTab: RootTab) {
        let resolvedTab: RootTab = (newTab == .search || settings.isTabVisibleInDock(newTab)) ? newTab : .bookshelf
        guard resolvedTab != selectedTab else { return }
        let dir = Self.transitionDirection(from: selectedTab, to: resolvedTab)
        visitedTabs.insert(resolvedTab)
        if resolvedTab != .search {
            lastPrimaryTab = resolvedTab
        }
        tabArrivalDirection[resolvedTab] = dir
        tabArrivalTokens[resolvedTab, default: 0] &+= 1
        selectedTab = resolvedTab
        dockVisibility.resetScroll()
    }

    private func reconcileVisibleTabState() {
        let reconciled = Self.reconcileTabStateOnVisibilityChange(
            selectedTab: selectedTab,
            lastPrimaryTab: lastPrimaryTab,
            visitedTabs: visitedTabs,
            visiblePrimaryTabs: settings.visiblePrimaryTabs
        )
        if visitedTabs != reconciled.visitedTabs {
            visitedTabs = reconciled.visitedTabs
        }
        if lastPrimaryTab != reconciled.lastPrimaryTab {
            lastPrimaryTab = reconciled.lastPrimaryTab
        }
        if selectedTab != reconciled.selectedTab {
            selectedTab = reconciled.selectedTab
            dockVisibility.resetScroll()
        }
    }

    private var mountedTabsStage: some View {
        let primaryTabs = settings.visiblePrimaryTabs
        let activeDockTab = (selectedTab == .search) ? lastPrimaryTab : selectedTab
        let navStyle = effectiveIPadNavigationStyle
        let dockHidden = dockVisibility.isHidden(for: selectedTab)
        let showMiniPlayer = ttsPlayer.isActive && selectedTab != .search

        return HStack(spacing: 0) {
            if navStyle == .leftSidebar && !dockHidden {
                IPadLeftNavigationSidebar(
                    primaryTabs: primaryTabs,
                    selectedTab: tabSelectionBinding,
                    palette: palette,
                    onSelectSearch: {
                        selectTab(.search)
                        searchFocusToken = UUID()
                    }
                )
                .transition(.move(edge: .leading).combined(with: .opacity))
            }

            ZStack {
                Group {
                    if palette.hasCustomCanvasBackdrop {
                        StudyCanvasBackgroundView(palette: palette)
                            .environment(\.dockOwnerTab, activeDockTab)
                    } else {
                        palette.canvasTop
                    }
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)

                tabRootPage(for: .bookshelf, active: selectedTab == .bookshelf, barrierKey: 0) {
                    BookshelfView()
                }
                tabRootPage(for: .discover, active: selectedTab == .discover, barrierKey: 0) {
                    DiscoverView()
                }
                tabRootPage(for: .aiCompanion, active: selectedTab == .aiCompanion, barrierKey: 0) {
                    AICompanionHubView()
                }
                tabRootPage(for: .journal, active: selectedTab == .journal, barrierKey: 0) {
                    NavigationStack {
                        ReadingStatsView(isRootTab: true)
                    }
                }
                tabRootPage(for: .settings, active: selectedTab == .settings, barrierKey: 0) {
                    SettingsView()
                }
                let searchBarrierKey = "\(externalSearchKeyword)|\(searchSubmitToken.uuidString)|\(searchFocusToken.uuidString)"
                tabRootPage(for: .search, active: selectedTab == .search, barrierKey: searchBarrierKey) {
                    SourceSearchView(
                        externalSearchKeyword: externalSearchKeyword,
                        submitToken: searchSubmitToken,
                        focusToken: searchFocusToken,
                        onOpenLocalBook: { book, readingTarget in
                            selectTab(.bookshelf)
                            if ingress.isLocked { pendingLocalSearchTarget = LocalSearchTarget(book: book, readingTarget: readingTarget) }
                            else { localSearchTarget = LocalSearchTarget(book: book, readingTarget: readingTarget) }
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) {
                if navStyle == .topCapsule && !dockHidden {
                    Color.clear
                        .frame(height: 68)
                        .allowsHitTesting(false)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !dockHidden {
                    VStack(spacing: 8) {
                        if showMiniPlayer {
                            TTSMiniPlayerBar(
                                player: ttsPlayer,
                                onExpand: { showAudioPlayer = true },
                                onClose: {
                                    withAnimation(AppMotion.gentle) {
                                        ttsPlayer.stop()
                                    }
                                }
                            )
                            .adaptiveHUDWidth()
                            .padding(.horizontal, 16)
                            .matchedTransitionSource(id: "mini-audio-player", in: dockNamespace)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        if navStyle == .bottomCapsule {
                            Color.clear
                                .frame(height: 68)
                                .allowsHitTesting(false)
                        }
                    }
                    .animation(AppMotion.snappy, value: showMiniPlayer)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .overlay(alignment: navStyle == .topCapsule ? .top : .bottom) {
                Group {
                    if !dockHidden && navStyle != .leftSidebar {
                        FloatingMorphTabDock(
                            dockVisibility: dockVisibility,
                            primaryTabs: primaryTabs,
                            activeDockTab: primaryTabs.contains(activeDockTab) ? activeDockTab : .bookshelf,
                            selectedTab: tabSelectionBinding,
                            palette: palette,
                            containerWidth: windowWidth,
                            onSelectSearch: {
                                selectTab(.search)
                                searchFocusToken = UUID()
                            }
                        )
                        .padding(.horizontal, (windowWidth > 0 && windowWidth < 360) ? 8 : 16)
                        .padding(.top, navStyle == .topCapsule ? 6 : 0)
                        .padding(.bottom, navStyle == .bottomCapsule ? 8 : 0)
                        .transition(.move(edge: navStyle == .topCapsule ? .top : .bottom).combined(with: .opacity))
                    }
                }
                .animation(AppMotion.snappy, value: dockHidden)
                .animation(AppMotion.snappy, value: navStyle)
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if newWidth > 0, abs(windowWidth - newWidth) > 2 {
                windowWidth = newWidth
            }
        }
        .background {
            globalKeyboardShortcuts(primaryTabs: primaryTabs)
        }
        .onDrop(of: [.fileURL, .item], isTargeted: $isFileDropTargeted) { providers in
            handleDroppedImportProviders(providers)
        }
        .overlay {
            if isFileDropTargeted {
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(palette.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                        .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .padding(14)
                    Label("松手导入书籍、主题包或书源", systemImage: "square.and.arrow.down.on.square.fill")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                        .liquidGlassSurface(palette, in: Capsule())
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(AppMotion.snappy, value: isFileDropTargeted)
        .tint(palette.accent)
        .environment(dockVisibility)
        .onAppear {
            reconcileVisibleTabState()
        }
        .onChange(of: settings.hiddenOptionalTabRawValues) { _, _ in
            reconcileVisibleTabState()
        }
        .onChange(of: selectedTab) { _, newValue in
            // Fallback for programmatic `selectedTab = ...` assignments outside `selectTab(_:)`.
            guard newValue == .search || settings.isTabVisibleInDock(newValue) else {
                reconcileVisibleTabState()
                return
            }
            if !visitedTabs.contains(newValue) {
                visitedTabs.insert(newValue)
            }
            if newValue != .search && lastPrimaryTab != newValue {
                lastPrimaryTab = newValue
            }
            dockVisibility.resetScroll()
        }
    }

    private func triggerLaunchAnimationIfNeeded(isWarmResume: Bool) {
        #if DEBUG
        if FeatureUITestFixture.enabled { return }
        #endif
        guard launchAnimationStore.isEnabled, !privacyLocked, activeLaunchAnimation == nil else { return }

        if isWarmResume {
            guard launchAnimationStore.playOnWarmResume,
                  let bg = lastBackgroundDate,
                  Date().timeIntervalSince(bg) >= 30 else { return }
            lastBackgroundDate = nil
        } else {
            guard !didPlayColdLaunch else { return }
            didPlayColdLaunch = true
        }

        let packID = themeManager.effectivePack(for: colorScheme).id
        activeLaunchAnimation = launchAnimationStore.resolvedAnimation(forThemePackID: packID)
    }

    private func configurePrivacy(authenticate: Bool = false) {
        lockManager.initialize(enabled: settings.appLockEnabled)
        let locked = privacyLocked
        ttsPlayer.setPrivacyLocked(locked)
        OfflineDownloadManager.shared.setPrivacyLocked(locked)
        AppDiagnosticLog.shared.setPrivacyLocked(locked)
        if locked {
            ThemeLiveBridgeCoordinator.shared.stop()
            NearbyPeerTransferService.shared.stopSession()
        }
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
                onBeginFile: { fileURL in
                    ExternalImportFeedbackStore.shared.begin(fileName: fileURL.lastPathComponent)
                },
                prepare: { try await AppFileImport.prepareExternal($0) },
                commit: { try commitIncomingFile($0, prepared: $1) },
                navigate: handleDeepLinkURL,
                reportFailure: { message in
                    AppDiagnosticLog.shared.error(.app, message)
                    ExternalImportFeedbackStore.shared.fail(message: message)
                }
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

    /// Handles `guanye://audio`, `guanye://resume`, `guanye://appearance`, and `guanye://open` deep links
    /// from WidgetKit, Control Center, Live Activities, Siri Shortcuts, and CoreSpotlight.
    private func handleDeepLinkURL(_ url: URL) {
        let host = url.host?.lowercased() ?? ""
        if host == "notes" {
            showDeepLinkNotesHub = true
            return
        }
        if host == "vocabulary" {
            showDeepLinkVocabulary = true
            return
        }
        if let themeReq = AppIntentRoute.themeInstallRequest(from: url) {
            deepLinkThemeInstall = themeReq
            return
        }
        if let booklistID = BooklistPlazaService.parseDeepLinkBooklistID(from: url) {
            deepLinkBooklistID = booklistID
            return
        }
        if host == "audio" {
            let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let action = queryItems.first(where: { $0.name == "action" })?.value?.lowercased()
            if action == "toggle" {
                if ttsPlayer.isActive { ttsPlayer.togglePlayPause() }
                return
            }
            if action == "quote" {
                if ttsPlayer.isActive { ttsPlayer.recordBlindListeningBookmark(asQuote: true) }
                return
            }
            let sleepMins = queryItems.first(where: { $0.name == "sleepMinutes" })?.value.flatMap(Int.init)
            if ttsPlayer.isActive {
                if let sleepMins, sleepMins > 0 { ttsPlayer.setSleepTimer(minutes: sleepMins) }
                showAudioPlayer = true
            } else {
                let descriptor = FetchDescriptor<Book>(sortBy: [SortDescriptor(\.lastReadAt, order: .reverse)])
                if let latestAudio = (try? modelContext.fetch(descriptor))?.first(where: {
                    $0.isInBookshelf && $0.isAudioBook && !PrivateBookshelfStore.shared.isPrivate($0.id)
                }) {
                    ttsPlayer.startAudioBook(
                        book: latestAudio,
                        modelContext: modelContext,
                        settings: settings,
                        apiConfig: apiConfig.snapshot
                    )
                    if let sleepMins, sleepMins > 0 { ttsPlayer.setSleepTimer(minutes: sleepMins) }
                    showAudioPlayer = true
                }
            }
            return
        }
        if host == "resume" {
            let targetID = RecentBookBridge.recentBookID
            let descriptor = FetchDescriptor<Book>(sortBy: [SortDescriptor(\.lastReadAt, order: .reverse)])
            let books = ((try? modelContext.fetch(descriptor)) ?? [])
                .filter { !PrivateBookshelfStore.shared.isPrivate($0.id) }
            let target = targetID.flatMap { id in books.first(where: { $0.id == id }) }
                ?? books.first(where: \.isInBookshelf)
            if let target {
                openDeepLinkedBook(target, chapterIndex: nil, paragraphIndex: nil)
            }
            return
        }
        if host == "appearance" {
            guard !ingress.isLocked else { return }
            let targetDark: Bool?
            if let explicit = AppIntentRoute.appearanceIsDark(from: url) {
                targetDark = explicit
            } else if AppIntentRoute.appearanceToggleRequested(from: url) {
                targetDark = !settings.effectiveIsDark
            } else {
                targetDark = nil
            }
            if let isDark = targetDark {
                withAnimation(.easeInOut(duration: 0.2)) {
                    settings.theme = isDark ? .dark : .paper
                    themeManager.appearanceMode = isDark ? .dark : .light
                }
            }
            return
        }
        if host == "web",
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let rawTarget = components.queryItems?.first(where: { $0.name == "url" })?.value,
           !rawTarget.isEmpty {
            selectedTab = .bookshelf
            webArticleImportURL = rawTarget
            return
        }
        if host == "open",
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let bookIDStr = components.queryItems?.first(where: { $0.name == "bookId" })?.value,
           let uuid = UUID(uuidString: bookIDStr) {
            let descriptor = FetchDescriptor<Book>(predicate: #Predicate { $0.id == uuid })
            if let book = try? modelContext.fetch(descriptor).first {
                let chapterIndex = components.queryItems?.first(where: { $0.name == "chapter" })?.value.flatMap(Int.init)
                let paragraphIndex = components.queryItems?.first(where: { $0.name == "paragraph" })?.value.flatMap(Int.init)
                if PrivateBookshelfStore.shared.isPrivate(book.id) {
                    guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
                          var presenter = scene.windows.first(where: \.isKeyWindow)?.rootViewController else {
                        return
                    }
                    while let presented = presenter.presentedViewController {
                        presenter = presented
                    }
                    let alert = UIAlertController(
                        title: "打开暗格藏书",
                        message: "该链接指向已锁定的暗格藏书，是否验证身份后打开？",
                        preferredStyle: .alert
                    )
                    alert.addAction(UIAlertAction(title: "取消", style: .cancel))
                    alert.addAction(UIAlertAction(title: "验证身份", style: .default) { _ in
                        Task { @MainActor in
                            if await PrivateBookshelfStore.shared.authenticate() {
                                openDeepLinkedBook(book, chapterIndex: chapterIndex, paragraphIndex: paragraphIndex)
                            }
                        }
                    })
                    presenter.present(alert, animated: true)
                } else {
                    openDeepLinkedBook(book, chapterIndex: chapterIndex, paragraphIndex: paragraphIndex)
                }
            }
        }
    }

    private func openDeepLinkedBook(_ book: Book, chapterIndex: Int?, paragraphIndex: Int?) {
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
        } else if let chapterIndex {
            let target = LocalLibraryReadingTarget(
                chapterID: nil,
                chapterIndex: max(0, chapterIndex),
                position: .paragraph(max(0, paragraphIndex ?? 0))
            )
            localSearchTarget = LocalSearchTarget(book: book, readingTarget: target)
        } else {
            audioReaderBook = book
        }
    }

    /// Called only by AppIngressCoordinator after its post-await unlock check.
    private func commitIncomingFile(_ url: URL, prepared: PreparedExternalImport) throws {
        let outcome = try AppFileImport.commitPreparedExternal(
            prepared,
            originalURL: url,
            themeManager: themeManager,
            settings: settings,
            modelContext: modelContext,
            ttsConfig: ttsPlayer.engineConfig
        )
        if outcome.importedBooksCount > 0 {
            selectTab(.bookshelf)
        } else if outcome.category == .widget, settings.isTabVisibleInDock(.journal) {
            selectTab(.journal)
        }
        AppDiagnosticLog.shared.info(.app, "外部文件导入完成[\(outcome.category.badgeTitle)]：\(outcome.message)")
        ExternalImportFeedbackStore.shared.succeed(category: outcome.category, message: outcome.message)
    }

    private func submitSearch() {
        searchSubmitToken = UUID()
    }

    /// Short-circuits ALL parent-driven SwiftUI diffing into root tabs during `selectedTab` flips
    /// (both outgoing and incoming tabs) while keeping each tab's `@Environment` / `@Query` / `@State` live.
    private struct TabContentBarrier<Key: Equatable, Content: View>: View, Equatable {
        let key: Key
        let content: Content

        nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
            MainActor.assumeIsolated {
                lhs.key == rhs.key
            }
        }

        var body: some View {
            content
        }
    }

    @ViewBuilder
    private func tabRootPage<Key: Equatable, Content: View>(
        for tab: RootTab,
        active: Bool,
        barrierKey: Key,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if settings.isTabVisibleInDock(tab) && (active || visitedTabs.contains(tab)) {
            let arrivalToken = reduceMotion ? 0 : (tabArrivalTokens[tab] ?? 0)
            let arrivalDir = tabArrivalDirection[tab] ?? 0
            // Pure-GPU arrival transform outside `TabContentBarrier`:
            // - Zero child subtree diffing (`TabContentBarrier.equatable()` stays intact)
            // - No `opacity` animation on the active tab (avoids whole-screen offscreen compositing)
            // - Only the newly-selected tab's token increments; the 5 inactive tabs never animate.
            TabContentBarrier(key: barrierKey, content: content())
                .equatable()
                .environment(\.dockOwnerTab, tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .keyframeAnimator(initialValue: CGSize.zero, trigger: arrivalToken) { view, offset in
                    view.offset(x: offset.width, y: offset.height)
                } keyframes: { _ in
                    KeyframeTrack {
                        MoveKeyframe(
                            arrivalToken == 0
                                ? .zero
                                : CGSize(width: arrivalDir * 8, height: arrivalDir == 0 ? 6 : 0)
                        )
                        SpringKeyframe(.zero, duration: 0.20, spring: .snappy(duration: 0.20, extraBounce: 0.0))
                    }
                }
                .opacity(active ? 1 : 0)
                .allowsHitTesting(active)
                .accessibilityHidden(!active)
                .zIndex(active ? 1 : 0)
                .animation(nil, value: active)
        }
    }

    // MARK: - Privacy Lock Overlay

    private var studyLockOverlay: some View {
        StudyLockOverlayView(manager: lockManager, palette: palette)
    }
}

/// Isolated subview so scroll-driven `isDockCollapsed` updates only re-render the dock, not the 5 root tabs.
private struct FloatingMorphTabDock: View {
    let dockVisibility: DockVisibilityStore
    let primaryTabs: [MainTabView.RootTab]
    let activeDockTab: MainTabView.RootTab
    @Binding var selectedTab: MainTabView.RootTab
    let palette: AppSkinPalette
    var containerWidth: CGFloat = 390
    let onSelectSearch: () -> Void
    @Namespace private var dockNamespace
    @State private var bounceCountByTab: [MainTabView.RootTab: Int] = [:]

    private func triggerTabFeedback(for tab: MainTabView.RootTab) {
        AppHaptics.soft(intensity: 0.45)
        bounceCountByTab[tab, default: 0] &+= 1
    }

    var body: some View {
        let collapsed = dockVisibility.isDockCollapsed
        let displayedTabs = collapsed ? [activeDockTab] : primaryTabs
        let isFivePlusOne = primaryTabs.count >= 5
        let isFourPlusOne = primaryTabs.count >= 4
        let effectiveWidth = containerWidth > 0 ? containerWidth : 390
        let isCompactViewport = effectiveWidth < 360
        let outerHorizontalPadding: CGFloat = isCompactViewport ? 16 : 32
        let dockSpacing: CGFloat = isCompactViewport ? 6 : (isFivePlusOne ? 8 : 10)
        let capsulePadH: CGFloat = isCompactViewport ? 3 : 4
        let searchOrbSize: CGFloat = isCompactViewport ? 44 : (isFivePlusOne ? 52 : 56)
        let defaultItemWidth: CGFloat = isFivePlusOne ? 52 : (isFourPlusOne ? 60 : 70)
        let maxFitItemWidth = floor(
            (effectiveWidth - outerHorizontalPadding - dockSpacing - searchOrbSize - capsulePadH * 2)
                / CGFloat(max(1, primaryTabs.count))
        )
        let itemWidth: CGFloat = min(defaultItemWidth, max(44, maxFitItemWidth))
        let dockHeight: CGFloat = isCompactViewport ? 46 : 50
        let iconSize: CGFloat = isCompactViewport ? 18 : (isFivePlusOne ? 19 : (isFourPlusOne ? 20 : 21))
        let customIconSize: CGFloat = isCompactViewport ? 23 : (isFivePlusOne ? 25 : (isFourPlusOne ? 27 : 28))
        let labelFontSize: CGFloat = isCompactViewport ? 9 : (isFivePlusOne ? 9.5 : (isFourPlusOne ? 10 : 10.5))

        GlassEffectContainer(spacing: dockSpacing) {
            HStack(spacing: dockSpacing) {
                HStack(spacing: 0) {
                    ForEach(displayedTabs) { tab in
                        let isSelected = (selectedTab == tab)
                        Button {
                            if collapsed {
                                dockVisibility.setCollapsed(false)
                            }
                            if selectedTab != tab {
                                triggerTabFeedback(for: tab)
                            }
                            selectedTab = tab
                        } label: {
                            Group {
                                if collapsed {
                                    HStack(spacing: 7) {
                                        DockBounceIcon(
                                            slot: tab.iconSlot,
                                            size: 20,
                                            weight: .semibold,
                                            customImageSize: 26,
                                            isSelected: isSelected,
                                            bounceTrigger: bounceCountByTab[tab] ?? 0
                                        )
                                        Text(tab.title)
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: dockHeight)
                                } else {
                                    VStack(spacing: 2) {
                                        DockBounceIcon(
                                            slot: tab.iconSlot,
                                            size: iconSize,
                                            weight: isSelected ? .semibold : .medium,
                                            customImageSize: customIconSize,
                                            isSelected: isSelected,
                                            bounceTrigger: bounceCountByTab[tab] ?? 0
                                        )
                                        .frame(height: isCompactViewport ? 22 : 25)
                                        Text(tab.title)
                                            .font(.system(size: labelFontSize, weight: isSelected ? .semibold : .medium))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)
                                    }
                                    .frame(width: itemWidth, height: dockHeight)
                                    .background {
                                        if isSelected {
                                            Capsule()
                                                .fill(palette.inkPrimary.opacity(palette.isDarkAppearance ? 0.14 : 0.08))
                                                .matchedGeometryEffect(id: "dock-active-pill", in: dockNamespace)
                                        }
                                    }
                                }
                            }
                            .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .ipadHoverHighlight()
                        .accessibilityLabel(collapsed ? "展开底部导航栏，当前\(tab.title)" : tab.title)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .animation(.spring(response: 0.22, dampingFraction: 0.88), value: selectedTab)
                .padding(.horizontal, capsulePadH)
                .padding(.vertical, isCompactViewport ? 3 : 4)
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)

                if collapsed {
                    Spacer(minLength: 0)
                }

                Button {
                    if collapsed {
                        dockVisibility.setCollapsed(false)
                    }
                    if selectedTab != .search {
                        triggerTabFeedback(for: .search)
                    }
                    onSelectSearch()
                } label: {
                    DockBounceIcon(
                        slot: .tabSearch,
                        size: isCompactViewport ? 18.5 : (isFivePlusOne ? 20 : 22),
                        weight: .semibold,
                        customImageSize: isCompactViewport ? 24 : (isFivePlusOne ? 27 : 30),
                        isSelected: selectedTab == .search,
                        bounceTrigger: bounceCountByTab[.search] ?? 0
                    )
                        .foregroundStyle(selectedTab == .search ? palette.accent : palette.inkPrimary)
                        .frame(width: searchOrbSize, height: searchOrbSize)
                        .background {
                            if selectedTab == .search {
                                Circle()
                                    .fill(palette.accent.opacity(0.14))
                            }
                        }
                        .animation(.spring(response: 0.22, dampingFraction: 0.88), value: selectedTab == .search)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .ipadHoverHighlight()
                .liquidGlassSurface(palette, in: Circle(), interactive: true)
                .accessibilityLabel("搜索")
                .accessibilityAddTraits(selectedTab == .search ? .isSelected : [])
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onEnded { value in
                        guard abs(value.translation.height) > abs(value.translation.width) else { return }
                        if value.translation.height < -14 {
                            dockVisibility.setCollapsed(true)
                        } else if value.translation.height > 14 {
                            dockVisibility.setCollapsed(false)
                        }
                    }
            )
            .animation(.spring(response: 0.34, dampingFraction: 0.84), value: collapsed)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: primaryTabs.count)
        }
    }
}

/// Isolated GPU-only bounce wrapper for a single dock icon (both SF Symbols and custom theme icons).
private struct DockBounceIcon: View {
    let slot: ThemeIconSlot
    let size: CGFloat
    let weight: Font.Weight
    let customImageSize: CGFloat
    let isSelected: Bool
    let bounceTrigger: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ThemeSlotIconView(
            slot: slot,
            size: size,
            weight: weight,
            customImageSize: customImageSize,
            isSelected: isSelected
        )
        .keyframeAnimator(initialValue: CGFloat(1.0), trigger: reduceMotion ? 0 : bounceTrigger) { content, scale in
            content.scaleEffect(scale)
        } keyframes: { _ in
            KeyframeTrack {
                SpringKeyframe(1.15, duration: 0.11, spring: .snappy(duration: 0.11, extraBounce: 0.18))
                SpringKeyframe(1.0, duration: 0.18, spring: .snappy(duration: 0.18, extraBounce: 0.08))
            }
        }
    }
}

extension MainTabView {
    @ViewBuilder
    private func globalKeyboardShortcuts(primaryTabs: [RootTab]) -> some View {
        Group {
            ForEach(Array(primaryTabs.enumerated()), id: \.element) { index, tab in
                if index < 9 {
                    Button("切换到\(tab.title)") {
                        selectTab(tab)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
            }
            Button("全局搜索") {
                selectTab(.search)
                searchFocusToken = UUID()
            }
            .keyboardShortcut("f", modifiers: .command)
        }
        .opacity(0.001)
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Copies dropped files from iPadOS Split View / Files / Safari into a safe temporary folder
    /// and forwards them through `ExternalURLRelay` so books, themes, backups, fonts, and sources
    /// all share the unified import pipeline.
    private func handleDroppedImportProviders(_ providers: [NSItemProvider]) -> Bool {
        let validProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.item.identifier)
                || $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !validProviders.isEmpty else { return false }

        let dropRoot = FileManager.default.temporaryDirectory.appendingPathComponent("DropImport", isDirectory: true)
        try? FileManager.default.createDirectory(at: dropRoot, withIntermediateDirectories: true)

        for provider in validProviders {
            let preferredType = provider.registeredTypeIdentifiers.first { id in
                guard let ut = UTType(id) else { return false }
                return ut.conforms(to: .data) || ut.conforms(to: .content) || ut.conforms(to: .archive)
            } ?? UTType.item.identifier

            provider.loadFileRepresentation(forTypeIdentifier: preferredType) { tempURL, _ in
                guard let tempURL else { return }
                let folder = dropRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let filename = tempURL.lastPathComponent.isEmpty ? "dropped-file" : tempURL.lastPathComponent
                let destination = folder.appendingPathComponent(filename)
                do {
                    if FileManager.default.fileExists(atPath: destination.path) {
                        try FileManager.default.removeItem(at: destination)
                    }
                    try FileManager.default.copyItem(at: tempURL, to: destination)
                    Task { @MainActor in
                        ExternalURLRelay.shared.enqueue(destination)
                    }
                } catch {
                    // Best-effort copy; ignore transient unreadable provider payloads.
                }
            }
        }
        return true
    }
}

/// Optional vertical Liquid Glass navigation sidebar for iPad landscape screens,
/// preserving custom theme icons and search orb while freeing vertical space.
private struct IPadLeftNavigationSidebar: View {
    let primaryTabs: [MainTabView.RootTab]
    @Binding var selectedTab: MainTabView.RootTab
    let palette: AppSkinPalette
    let onSelectSearch: () -> Void
    @Namespace private var sidebarNamespace

    var body: some View {
        VStack(spacing: 10) {
            VStack(spacing: 6) {
                ForEach(primaryTabs) { tab in
                    let isSelected = (selectedTab == tab)
                    Button {
                        AppHaptics.soft(intensity: 0.45)
                        selectedTab = tab
                    } label: {
                        VStack(spacing: 4) {
                            ThemeSlotIconView(
                                slot: tab.iconSlot,
                                size: 21,
                                weight: isSelected ? .semibold : .medium,
                                customImageSize: 28,
                                isSelected: isSelected
                            )
                            .frame(height: 28)
                            Text(tab.title)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                        .frame(width: 66, height: 56)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(palette.inkPrimary.opacity(palette.isDarkAppearance ? 0.14 : 0.08))
                                    .matchedGeometryEffect(id: "ipad-sidebar-pill", in: sidebarNamespace)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .ipadHoverHighlight()
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .animation(.spring(response: 0.26, dampingFraction: 0.86), value: selectedTab)
            .padding(6)
            .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: true)

            Button {
                AppHaptics.soft(intensity: 0.45)
                onSelectSearch()
            } label: {
                ThemeSlotIconView(
                    slot: .tabSearch,
                    size: 22,
                    weight: .semibold,
                    customImageSize: 30,
                    isSelected: selectedTab == .search
                )
                .foregroundStyle(selectedTab == .search ? palette.accent : palette.inkPrimary)
                .frame(width: 56, height: 56)
                .background {
                    if selectedTab == .search {
                        Circle().fill(palette.accent.opacity(0.14))
                    }
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .ipadHoverHighlight()
            .liquidGlassSurface(palette, in: Circle(), interactive: true)
            .animation(AppMotion.snappy, value: selectedTab == .search)
            .accessibilityLabel("搜索")
            .accessibilityAddTraits(selectedTab == .search ? .isSelected : [])

            Spacer()
        }
        .padding(.top, 16)
        .padding(.horizontal, 10)
        .frame(width: 96)
    }
}
