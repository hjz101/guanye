import CoreSpotlight
import Observation
import SwiftData
import SwiftUI
import UIKit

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

private struct DockOwnerTabKey: EnvironmentKey {
    static let defaultValue: MainTabView.RootTab? = nil
}

extension EnvironmentValues {
    var dockOwnerTab: MainTabView.RootTab? {
        get { self[DockOwnerTabKey.self] }
        set { self[DockOwnerTabKey.self] = newValue }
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
}

struct MainTabView: View {
    enum RootTab: String, CaseIterable, Identifiable {
        case bookshelf
        case discover
        case journal
        case settings
        case search

        var id: String { rawValue }

        var title: String {
            switch self {
            case .bookshelf: return "书架"
            case .discover: return "发现"
            case .journal: return "手账"
            case .settings: return "设置"
            case .search: return "搜索"
            }
        }

        func displayTitle(for mode: AppWorkspaceMode) -> String {
            guard mode == .cinema else { return title }
            switch self {
            case .bookshelf: return "影院"
            case .discover: return "排行"
            case .journal: return "手账"
            case .settings: return "设置"
            case .search: return "搜片"
            }
        }

        var cinemaSymbol: String {
            switch self {
            case .bookshelf: return "film.stack"
            case .discover: return "flame"
            case .journal: return "clock.badge.checkmark"
            case .settings: return "gearshape"
            case .search: return "magnifyingglass"
            }
        }

        var iconSlot: ThemeIconSlot {
            switch self {
            case .bookshelf: return .tabBookshelf
            case .discover: return .tabDiscover
            case .journal: return .tabJournal
            case .settings: return .tabSettings
            case .search: return .tabSearch
            }
        }

        static func primaryTabs(fourPlusOne: Bool) -> [RootTab] {
            fourPlusOne
                ? [.bookshelf, .discover, .journal, .settings]
                : [.bookshelf, .discover, .settings]
        }
    }

    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer

    @State private var uiBridge = LegadoUIBridge.shared
    @State private var launchAnimationStore = LaunchAnimationStore.shared
    @State private var activeLaunchAnimation: LaunchAnimationItem?
    @State private var didPlayColdLaunch = false
    @State private var isMainContentMounted = true
    @State private var lastBackgroundDate: Date?
    @State private var lockManager = AppLockManager()
    @State private var ingress = AppIngressCoordinator<PreparedExternalImport>()
    @State private var pendingAudioReaderBook: Book?
    @State private var workspaceStore = AppWorkspaceStore.shared
    @State private var dockVisibility = DockVisibilityStore()
    @State private var selectedTab: RootTab = .bookshelf
    @State private var lastPrimaryTab: RootTab = .bookshelf
    @State private var visitedTabs: Set<RootTab> = [.bookshelf]
    @State private var searchQuery = ""
    @State private var searchSubmitToken = UUID()
    @State private var searchFocusToken = UUID()
    @State private var cinemaSelectedTab: RootTab = .bookshelf
    @State private var cinemaLastPrimaryTab: RootTab = .bookshelf
    @State private var cinemaVisitedTabs: Set<RootTab> = [.bookshelf]
    @State private var cinemaSearchQuery = ""
    @State private var cinemaSearchFocusToken = UUID()
    @Namespace private var dockNamespace
    @State private var showAudioPlayer = false
    @State private var audioReaderBook: Book?
    @State private var deepLinkMangaBook: Book?
    @State private var deepLinkVideoBook: Book?
    @State private var localSearchTarget: LocalSearchTarget?
    @State private var pendingLocalSearchTarget: LocalSearchTarget?
    @State private var webArticleImportURL: String?
    @State private var showDeepLinkNotesHub = false
    @State private var showDeepLinkVocabulary = false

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

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var privacyLocked: Bool {
        settings.appLockEnabled && (!lockManager.isInitialized || lockManager.isLocked || scenePhase != .active)
    }

    var body: some View {
        AnyView(mainLayeredStage)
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
            .onOpenURL { url in
                handleIncomingURL(url)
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
                drainPendingAppIntentRoutes()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    drainPendingAppIntentRoutes()
                }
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

    private func handleIncomingURL(_ url: URL) {
        let scheme = url.scheme?.lowercased()
        if url.isFileURL || scheme == AppIntentRoute.scheme || scheme == "http" || scheme == "https" {
            isMainContentMounted = true
            activeLaunchAnimation = nil
            didPlayColdLaunch = true
            if url.isFileURL {
                AppDiagnosticLog.shared.info(.app, "收到外部文件导入：\(url.lastPathComponent)")
            }
        }
        ingress.receive(url, lockManager: lockManager, lockEnabled: settings.appLockEnabled, sceneActive: scenePhase == .active)
        configurePrivacy(authenticate: true)
    }

    private var mainLayeredStage: some View {
        ZStack {
            if isMainContentMounted {
                AnyView(mountedTabsStage)
            } else {
                Color.clear.ignoresSafeArea()
            }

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
                lockManager.lockIfNeeded(enabled: settings.appLockEnabled)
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
            } else {
                configurePrivacy()
                if lastBackgroundDate != nil {
                    triggerLaunchAnimationIfNeeded(isWarmResume: true)
                }
            }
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

    private var mountedTabsStage: some View {
        let isCinema = workspaceStore.mode == .cinema
        let primaryTabs = RootTab.primaryTabs(fourPlusOne: settings.tabBarFourPlusOneEnabled)
        let currentTab = isCinema ? cinemaSelectedTab : selectedTab
        let currentLastPrimary = isCinema ? cinemaLastPrimaryTab : lastPrimaryTab
        let activeDockTab = (currentTab == .search) ? currentLastPrimary : currentTab
        let activeTabBinding = Binding<RootTab>(
            get: { isCinema ? cinemaSelectedTab : selectedTab },
            set: { newVal in
                if isCinema { cinemaSelectedTab = newVal }
                else { selectedTab = newVal }
            }
        )

        return ZStack {
            if isCinema {
                cinemaTabsStage
                    .transition(.opacity)
            } else {
                readingTabsStage
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.16) : AppMotion.gentle, value: workspaceStore.mode)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !dockVisibility.isHidden(for: currentTab) {
                VStack(spacing: 8) {
                    if !isCinema && ttsPlayer.isActive && selectedTab != .search {
                        TTSMiniPlayerBar(
                            player: ttsPlayer,
                            onExpand: { showAudioPlayer = true },
                            onClose: {
                                withAnimation(AppMotion.gentle) {
                                    ttsPlayer.stop()
                                }
                            }
                        )
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    Color.clear
                        .frame(height: 68)
                        .allowsHitTesting(false)
                }
                .animation(AppMotion.snappy, value: ttsPlayer.isActive)
                .animation(AppMotion.snappy, value: currentTab)
            }
        }
        .overlay(alignment: .bottom) {
            let dockHidden = dockVisibility.isHidden(for: currentTab)
            Group {
                if !dockHidden {
                    FloatingMorphTabDock(
                        dockVisibility: dockVisibility,
                        workspaceMode: workspaceStore.mode,
                        primaryTabs: primaryTabs,
                        activeDockTab: primaryTabs.contains(activeDockTab) ? activeDockTab : .bookshelf,
                        selectedTab: activeTabBinding,
                        palette: palette,
                        onSelectSearch: {
                            withAnimation(AppMotion.snappy) {
                                if isCinema {
                                    cinemaSelectedTab = .search
                                    cinemaSearchFocusToken = UUID()
                                } else {
                                    selectedTab = .search
                                    searchFocusToken = UUID()
                                }
                            }
                        },
                        onToggleWorkspaceMode: toggleWorkspaceMode
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(AppMotion.snappy, value: dockHidden)
        }
        .tint(palette.accent)
        .environment(dockVisibility)
        .onChange(of: selectedTab) { _, newValue in
            if newValue != .search {
                lastPrimaryTab = newValue
            }
            visitedTabs.insert(newValue)
            dockVisibility.resetScroll()
        }
        .onChange(of: cinemaSelectedTab) { _, newValue in
            if newValue != .search {
                cinemaLastPrimaryTab = newValue
            }
            cinemaVisitedTabs.insert(newValue)
            dockVisibility.resetScroll()
        }
        .onChange(of: settings.tabBarFourPlusOneEnabled) { _, enabled in
            if !enabled && selectedTab == .journal { selectedTab = .bookshelf }
            if !enabled && lastPrimaryTab == .journal { lastPrimaryTab = .bookshelf }
            if !enabled && cinemaSelectedTab == .journal { cinemaSelectedTab = .bookshelf }
            if !enabled && cinemaLastPrimaryTab == .journal { cinemaLastPrimaryTab = .bookshelf }
        }
    }

    private var readingTabsStage: some View {
        ZStack {
            tabRootPage(for: .bookshelf, active: selectedTab == .bookshelf, visited: visitedTabs) {
                BookshelfView()
            }
            tabRootPage(for: .discover, active: selectedTab == .discover, visited: visitedTabs) {
                DiscoverView()
            }
            if settings.tabBarFourPlusOneEnabled {
                tabRootPage(for: .journal, active: selectedTab == .journal, visited: visitedTabs) {
                    NavigationStack {
                        ReadingStatsView(isRootTab: true)
                    }
                }
            }
            tabRootPage(for: .settings, active: selectedTab == .settings, visited: visitedTabs) {
                SettingsView()
            }
            tabRootPage(for: .search, active: selectedTab == .search, visited: visitedTabs) {
                SourceSearchView(
                    searchText: $searchQuery,
                    submitToken: searchSubmitToken,
                    focusToken: searchFocusToken,
                    onSubmitSearch: submitSearch,
                    onOpenLocalBook: { book, readingTarget in
                        selectedTab = .bookshelf
                        if ingress.isLocked { pendingLocalSearchTarget = LocalSearchTarget(book: book, readingTarget: readingTarget) }
                        else { localSearchTarget = LocalSearchTarget(book: book, readingTarget: readingTarget) }
                    }
                )
            }
        }
    }

    private var cinemaTabsStage: some View {
        ZStack {
            tabRootPage(for: .bookshelf, active: cinemaSelectedTab == .bookshelf, visited: cinemaVisitedTabs) {
                CinemaShelfView()
            }
            tabRootPage(for: .discover, active: cinemaSelectedTab == .discover, visited: cinemaVisitedTabs) {
                CinemaDiscoverView()
            }
            if settings.tabBarFourPlusOneEnabled {
                tabRootPage(for: .journal, active: cinemaSelectedTab == .journal, visited: cinemaVisitedTabs) {
                    CinemaJournalView()
                }
            }
            tabRootPage(for: .settings, active: cinemaSelectedTab == .settings, visited: cinemaVisitedTabs) {
                CinemaSettingsView()
            }
            tabRootPage(for: .search, active: cinemaSelectedTab == .search, visited: cinemaVisitedTabs) {
                CinemaSearchView(
                    searchText: $cinemaSearchQuery,
                    focusToken: cinemaSearchFocusToken
                )
            }
        }
    }

    private func toggleWorkspaceMode() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        dockVisibility.resetScroll()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            workspaceStore.toggleMode()
        }
        let msg = workspaceStore.mode == .cinema
            ? "已切换至影院模式 · 长按影院可切回书架"
            : "已切回阅读模式 · 长按书架可进入影院"
        uiBridge.showToast(msg)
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
                prepare: { try await AppFileImport.prepareExternal($0) },
                commit: { try commitIncomingFile($0, prepared: $1) },
                navigate: handleDeepLinkURL,
                reportFailure: { message in
                    AppDiagnosticLog.shared.error(.app, message)
                    uiBridge.showToast(message, long: true)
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
        if host == "audio" {
            let sleepMins = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "sleepMinutes" })?.value.flatMap(Int.init)
            if ttsPlayer.isActive {
                if let sleepMins, sleepMins > 0 { ttsPlayer.setSleepTimer(minutes: sleepMins) }
                showAudioPlayer = true
            } else {
                let descriptor = FetchDescriptor<Book>(sortBy: [SortDescriptor(\.lastReadAt, order: .reverse)])
                if let latestAudio = (try? modelContext.fetch(descriptor))?.first(where: { $0.isInBookshelf && $0.isAudioBook }) {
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
            let books = (try? modelContext.fetch(descriptor)) ?? []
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
                openDeepLinkedBook(book, chapterIndex: chapterIndex, paragraphIndex: paragraphIndex)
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
            modelContext: modelContext
        )
        if outcome.importedBooksCount > 0 {
            selectedTab = .bookshelf
        }
        AppDiagnosticLog.shared.info(.app, "外部文件导入完成：\(outcome.message)")
        uiBridge.showToast(outcome.message, long: true)
    }

    private func submitSearch() {
        searchSubmitToken = UUID()
    }

    @ViewBuilder
    private func tabRootPage<Content: View>(
        for tab: RootTab,
        active: Bool,
        visited: Set<RootTab>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if active || visited.contains(tab) {
            content()
                .environment(\.dockOwnerTab, tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(active ? 1 : 0)
                .scaleEffect(active || reduceMotion ? 1.0 : 0.988)
                .allowsHitTesting(active)
                .accessibilityHidden(!active)
                .zIndex(active ? 1 : 0)
                .animation(reduceMotion ? .easeInOut(duration: 0.14) : AppMotion.snappy, value: active)
        }
    }

    // MARK: - Privacy Lock Overlay

    private var studyLockOverlay: some View {
        StudyAppLockView(manager: lockManager, palette: palette)
    }
}

/// Isolated subview so scroll-driven `isDockCollapsed` updates only re-render the dock, not the 5 root tabs.
private struct FloatingMorphTabDock: View {
    let dockVisibility: DockVisibilityStore
    let workspaceMode: AppWorkspaceMode
    let primaryTabs: [MainTabView.RootTab]
    let activeDockTab: MainTabView.RootTab
    @Binding var selectedTab: MainTabView.RootTab
    let palette: AppSkinPalette
    let onSelectSearch: () -> Void
    let onToggleWorkspaceMode: () -> Void
    @Namespace private var dockNamespace
    @State private var didTriggerLongPress = false

    @ViewBuilder
    private func dockIcon(
        for tab: MainTabView.RootTab,
        size: CGFloat,
        weight: Font.Weight,
        customImageSize: CGFloat
    ) -> some View {
        if workspaceMode == .cinema {
            Image(systemName: tab.cinemaSymbol)
                .font(.system(size: size, weight: weight))
        } else {
            ThemeSlotIconView(
                slot: tab.iconSlot,
                size: size,
                weight: weight,
                customImageSize: customImageSize
            )
        }
    }

    var body: some View {
        let collapsed = dockVisibility.isDockCollapsed
        let displayedTabs = collapsed ? [activeDockTab] : primaryTabs
        let isFourPlusOne = primaryTabs.count >= 4

        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 0) {
                    ForEach(displayedTabs) { tab in
                        let isSelected = (selectedTab == tab)
                        let labelTitle = tab.displayTitle(for: workspaceMode)
                        let supportsWorkspaceSwitch = (tab == .bookshelf) || collapsed

                        Button {
                            if didTriggerLongPress {
                                didTriggerLongPress = false
                                return
                            }
                            if collapsed {
                                dockVisibility.setCollapsed(false)
                            }
                            selectedTab = tab
                        } label: {
                            Group {
                                if collapsed {
                                    HStack(spacing: 7) {
                                        dockIcon(for: tab, size: 20, weight: .semibold, customImageSize: 26)
                                        Text(labelTitle)
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(height: 50)
                                } else {
                                    VStack(spacing: 2) {
                                        dockIcon(
                                            for: tab,
                                            size: isFourPlusOne ? 20 : 21,
                                            weight: isSelected ? .semibold : .medium,
                                            customImageSize: isFourPlusOne ? 27 : 28
                                        )
                                        .frame(height: 26)
                                        Text(labelTitle)
                                            .font(.system(size: isFourPlusOne ? 10 : 10.5, weight: isSelected ? .semibold : .medium))
                                            .lineLimit(1)
                                    }
                                    .frame(width: isFourPlusOne ? 60 : 70, height: 50)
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
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.45)
                                .onEnded { _ in
                                    guard supportsWorkspaceSwitch else { return }
                                    didTriggerLongPress = true
                                    onToggleWorkspaceMode()
                                }
                        )
                        .accessibilityLabel(collapsed ? "展开底部导航栏，当前\(labelTitle)" : labelTitle)
                        .accessibilityHint(supportsWorkspaceSwitch ? "长按可切换阅读与影院模式" : "")
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .liquidGlassSurface(palette, in: Capsule(), interactive: true)

                if collapsed {
                    Spacer(minLength: 0)
                }

                Button {
                    if collapsed {
                        dockVisibility.setCollapsed(false)
                    }
                    onSelectSearch()
                } label: {
                    dockIcon(for: .search, size: 22, weight: .semibold, customImageSize: 30)
                        .foregroundStyle(selectedTab == .search ? palette.accent : palette.inkPrimary)
                        .frame(width: 56, height: 56)
                        .background {
                            if selectedTab == .search {
                                Circle()
                                    .fill(palette.accent.opacity(0.14))
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .liquidGlassSurface(palette, in: Circle(), interactive: true)
                .accessibilityLabel(workspaceMode == .cinema ? "搜片" : "搜索")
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
            .animation(.spring(response: 0.26, dampingFraction: 0.86), value: selectedTab)
        }
    }
}
