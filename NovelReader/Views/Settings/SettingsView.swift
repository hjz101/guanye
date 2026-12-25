import SwiftData
import SwiftUI

/// Settings Dashboard: Journal 7-Day Mini Chart + unified Appearance & Theme Entry
/// followed by direct Level-1 single-line grouped entries.
struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer
    @State private var eyeCare = EyeCareSettingsStore.shared
    @Query private var bookSources: [BookSourceRecord]
    @Query private var replaceRules: [ReplaceRule]
    @Query private var readingSessions: [ReadingSession]

    private struct JournalStripSummary {
        let signature: String
        let todayMinutes: Int
        let streakDays: Int
        let last7DayPoints: [DailyReadingPoint]
    }

    enum SettingsDetailRoute: String, CaseIterable, Identifiable, Hashable {
        case readingStats
        case themeStudio
        case bookSources
        case customAPI
        case opds
        case ipadLayout
        case eyeCare
        case sceneAutomation
        case ttsEngine
        case aiCompanion
        case notesLibrary
        case replaceRules
        case highlightRules
        case contextualTypesetting
        case smartFormat
        case cloudSpace
        case iCloudSync
        case webDAV
        case timeMachine
        case wifiTransfer
        case offlineDownloads
        case cacheStorage
        case diagnosticLogs
        case rulesHub
        case syncBackupHub
        case transferStorageHub

        var id: String { rawValue }
    }

    @State private var highlightRuleStore = HighlightRuleStore.shared
    @State private var contextualTypesettingStore = ContextualTypesettingStore.shared
    @State private var aiCompanion = AIReadingCompanionStore.shared
    @State private var showTypographySheet = false
    @State private var coverCacheBytes: Int64 = 0
    @State private var cacheSizeRefreshToken = 0
    @State private var detailedLoggingEnabled = AppDiagnosticLog.shared.isDetailedLoggingEnabled
    @State private var hasDiagnosticAlert = AppDiagnosticLog.shared.hasUnresolvedCrashOrAbnormalExit
    @State private var cachedJournalStrip: JournalStripSummary?
    @State private var containerWidth: CGFloat = 390
    @State private var selectedSplitRoute: SettingsDetailRoute = .themeStudio
    @State private var navigationPath: [SettingsDetailRoute] = []
    @State private var activeFanModule: SettingsFanModule = .typography
    @State private var showSearchField = false
    @State private var searchQuery: String = ""

    private var isSplitMode: Bool {
        AdaptiveLayoutMetrics.isWideSplitEligible(width: containerWidth)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    private var journalStripSignature: String {
        let latest = readingSessions.max(by: { $0.recordedAt < $1.recordedAt })
        let todayKey = ReadingStatsCalculator.dayKey(for: .now)
        return "\(todayKey)|\(readingSessions.count)|\(latest?.recordedAt.timeIntervalSince1970 ?? 0)|\(latest?.durationSeconds ?? 0)"
    }

    private func computeJournalStrip(signature: String) -> JournalStripSummary {
        let snapshots = readingSessions.map {
            ReadingSessionSnapshot(
                bookTitle: $0.bookTitle,
                dayKey: $0.dayKey,
                durationSeconds: $0.durationSeconds
            )
        }
        return JournalStripSummary(
            signature: signature,
            todayMinutes: ReadingStatsCalculator.todayMinutes(sessions: snapshots),
            streakDays: ReadingStatsCalculator.streakDays(sessions: snapshots),
            last7DayPoints: ReadingStatsCalculator.last7Days(sessions: snapshots)
        )
    }

    private var enabledSourcesCount: Int {
        bookSources.filter(\.enabled).count
    }

    private var enabledReplaceCount: Int {
        replaceRules.filter(\.isEnabled).count
    }

    var body: some View {
        let stripSig = journalStripSignature
        let journalStrip = (cachedJournalStrip?.signature == stripSig ? cachedJournalStrip : nil)
            ?? computeJournalStrip(signature: stripSig)

        return AnyView(
            Group {
                if isSplitMode {
                    HStack(spacing: 0) {
                        AnyView(settingsScrollStage(journalStrip: journalStrip))
                            .frame(width: 356)
                            .tabForegroundEntrance(for: .settings)
                            .groupedStudyCanvas(palette)

                        Rectangle()
                            .fill(palette.cardBorder.opacity(0.55))
                            .frame(width: 0.8)
                            .ignoresSafeArea()

                        NavigationStack {
                            settingsDestinationView(for: selectedSplitRoute)
                        }
                        .id(selectedSplitRoute)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    NavigationStack(path: $navigationPath) {
                        // Stack guard: keeps SettingsView.Body < 8 KB for iOS 1 MB main-thread stack.
                        AnyView(settingsFanStage(journalStrip: journalStrip))
                            .tabForegroundEntrance(for: .settings)
                            .groupedStudyCanvas(palette)
                            .toolbar(.hidden, for: .navigationBar)
                            .navigationDestination(for: SettingsDetailRoute.self) { route in
                                settingsDestinationView(for: route)
                            }
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                if newWidth > 0, abs(containerWidth - newWidth) > 2 {
                    containerWidth = newWidth
                }
            }
            .task(id: stripSig) {
                if cachedJournalStrip?.signature != stripSig {
                    cachedJournalStrip = journalStrip
                }
            }
            .sheet(isPresented: $showTypographySheet) {
                ReaderSettingsSheet(showHeaderPreview: true) {}
                    .presentationDetents([.height(580), .large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
            }
            .task(id: cacheSizeRefreshToken) {
                let bytes = await Task.detached(priority: .utility) {
                    CoverImageCache.shared.diskCacheSizeBytes() + AudioEpisodeCache.shared.diskCacheSizeBytes()
                }.value
                coverCacheBytes = bytes
            }
            .onReceive(NotificationCenter.default.publisher(for: CoverImageCache.didChange)) { _ in
                cacheSizeRefreshToken += 1
            }
            .onReceive(NotificationCenter.default.publisher(for: AudioEpisodeCache.didChange)) { _ in
                cacheSizeRefreshToken += 1
            }
            .onAppear {
                detailedLoggingEnabled = AppDiagnosticLog.shared.isDetailedLoggingEnabled
                hasDiagnosticAlert = AppDiagnosticLog.shared.hasUnresolvedCrashOrAbnormalExit
            }
        )
    }

    @ViewBuilder
    private func settingsRouteLink<Label: View>(
        _ route: SettingsDetailRoute,
        @ViewBuilder label: () -> Label
    ) -> some View {
        if isSplitMode {
            let isSelected = selectedSplitRoute == route
            Button {
                withAnimation(AppMotion.snappy) {
                    selectedSplitRoute = route
                }
            } label: {
                label()
                    .background(
                        isSelected ? palette.accent.opacity(0.10) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
            .ipadHoverHighlight()
        } else {
            NavigationLink {
                settingsDestinationView(for: route)
            } label: {
                label()
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
        }
    }

    private func settingsDestinationView(for route: SettingsDetailRoute) -> AnyView {
        switch route {
        case .readingStats: return AnyView(ReadingStatsView())
        case .themeStudio: return AnyView(ThemeStudioView())
        case .bookSources: return AnyView(BookSourceManagerView())
        case .customAPI: return AnyView(CustomAPISettingsView())
        case .opds: return AnyView(OPDSCatalogListView())
        case .ipadLayout: return AnyView(IPadLayoutSettingsView())
        case .eyeCare: return AnyView(EyeCareSettingsView())
        case .sceneAutomation: return AnyView(SceneAutomationSettingsView())
        case .ttsEngine: return AnyView(TTSEngineConfigView())
        case .aiCompanion: return AnyView(AICompanionSettingsView())
        case .notesLibrary: return AnyView(ReadingNotesLibraryView())
        case .replaceRules: return AnyView(ReplaceRulesView())
        case .highlightRules: return AnyView(HighlightRulesView())
        case .contextualTypesetting: return AnyView(ContextualTypesettingView())
        case .smartFormat: return AnyView(WebNovelSmartFormatSettingsView())
        case .cloudSpace: return AnyView(GuanyeCloudSpaceView())
        case .iCloudSync: return AnyView(CloudKitSyncSettingsView())
        case .webDAV: return AnyView(WebDAVSettingsView())
        case .timeMachine: return AnyView(LocalBackupTimeMachineView())
        case .wifiTransfer: return AnyView(WiFiTransferView())
        case .offlineDownloads: return AnyView(OfflineDownloadCenterView())
        case .cacheStorage: return AnyView(CacheStorageView())
        case .diagnosticLogs: return AnyView(DiagnosticLogsView())
        case .rulesHub: return AnyView(SettingsRulesAndPurificationHubView())
        case .syncBackupHub: return AnyView(SettingsSyncAndBackupHubView())
        case .transferStorageHub: return AnyView(SettingsTransferAndStorageHubView())
        }
    }

    /// Primary iPhone / compact layout: Direction M architectural folding silk fan.
    private func settingsFanStage(journalStrip: JournalStripSummary) -> some View {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(spacing: 0) {
            // 1. Minimal Top Header (Settings Title + Search Orb + Appearance Orb)
            HStack(alignment: .center, spacing: 10) {
                Text("设置")
                    .font(.appTitle(size: 30, weight: .bold, palette: palette))
                    .foregroundStyle(palette.inkPrimary)

                Spacer()

                LiquidGlassIconOrb(palette: palette) {
                    withAnimation(AppMotion.snappy) {
                        if showSearchField {
                            searchQuery = ""
                            showSearchField = false
                        } else {
                            showSearchField = true
                        }
                    }
                } label: {
                    Image(systemName: showSearchField ? "xmark" : "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.inkPrimary)
                }
                .accessibilityLabel(showSearchField ? "关闭设置搜索" : "搜索设置")

                appearanceModeOrb
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)

            if showSearchField || !trimmedQuery.isEmpty {
                SettingsInlineSearchBar(query: $searchQuery, palette: palette)
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if !trimmedQuery.isEmpty {
                ScrollView {
                    SettingsSearchResultsList(
                        query: trimmedQuery,
                        palette: palette,
                        onOpenTypographySheet: { showTypographySheet = true },
                        routeLink: { route, item in
                            settingsRouteLink(route) {
                                SettingsSearchHitRow(item: item, palette: palette)
                            }
                        }
                    )
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 104)
                }
            } else {
                Spacer(minLength: 10)

                SettingsFoldingFanStageView(
                    palette: palette,
                    activeModule: $activeFanModule,
                    subtitleForModule: { fanSubtitle(for: $0, journalStrip: journalStrip) },
                    actionsForModule: { fanActions(for: $0) },
                    secondaryRowForModule: { fanSecondaryRow(for: $0, journalStrip: journalStrip) },
                    onNavigate: { route in
                        navigationPath.append(route)
                    }
                )
                .padding(.horizontal, 6)

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    Text("左右轻拨扇面切换")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted.opacity(0.6))
                    Text("观页 v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.5")")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkMuted)
                }
                .padding(.bottom, 94)
            }
        }
        .animation(AppMotion.snappy, value: showSearchField)
    }

    private var appearanceModeOrb: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                themeManager.appearanceMode = (colorScheme == .dark) ? .light : .dark
            }
        } label: {
            Image(systemName: colorScheme == .dark ? "sun.max.fill" : "moon.stars.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 40, height: 40)
                .liquidGlassSurface(palette, in: Circle(), interactive: true)
        }
        .buttonStyle(StudyCardPressStyle(pressedScale: 0.94))
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Circle())
        .contextMenu {
            ForEach(AppAppearanceMode.allCases) { mode in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        themeManager.appearanceMode = mode
                    }
                } label: {
                    if themeManager.appearanceMode == mode {
                        Label(mode.displayName, systemImage: "checkmark")
                    } else {
                        Text(mode.displayName)
                    }
                }
            }
        }
        .accessibilityLabel("切换浅色与深色模式")
    }

    private func fanSubtitle(for module: SettingsFanModule, journalStrip: JournalStripSummary) -> String {
        switch module {
        case .appearance:
            let modeText = themeManager.autoSwitchDayNightPacks ? "昼夜双主题" : "单主题"
            return "\(activePack.name) · \(modeText)"
        case .sources:
            let apiStatus = apiConfig.baseURL.isEmpty ? "OPDS" : "OPDS · API"
            return "\(enabledSourcesCount) 书源启用 · \(apiStatus)"
        case .typography:
            return "\(settings.activeFontDisplayName) \(Int(settings.fontSize))pt · \(eyeCare.isEnabled ? "护眼开启" : "标准显示")"
        case .companion:
            let aiText = aiCompanion.isConfigured ? "AI 已配置" : "AI 待配置"
            return "\(ttsPlayer.selectedVoiceDisplayName) · \(aiText)"
        case .cloudSystem:
            let cloudText = ThemeStoreClient.shared.hubUser != nil ? "云空间已登录" : "云端与本地备份"
            let cacheText = ByteCountFormatter.string(fromByteCount: coverCacheBytes, countStyle: .file)
            return "\(cloudText) · \(cacheText)"
        }
    }

    private func fanActions(for module: SettingsFanModule) -> [SettingsFanPillAction] {
        switch module {
        case .appearance:
            return [
                SettingsFanPillAction(id: "theme", title: "主题工坊", systemImage: "paintpalette", route: .themeStudio),
                SettingsFanPillAction(
                    id: "scene",
                    title: "昼夜换肤",
                    systemImage: "circle.lefthalf.filled",
                    isHighlighted: SceneAutomationStore.shared.isEnabled,
                    route: .sceneAutomation
                ),
                SettingsFanPillAction(
                    id: "eyecare",
                    title: "护眼",
                    systemImage: "eye",
                    isHighlighted: eyeCare.isEnabled,
                    route: .eyeCare
                )
            ]
        case .sources:
            return [
                SettingsFanPillAction(id: "sources", title: "开源书源", systemImage: "tray.2", isHighlighted: enabledSourcesCount > 0, route: .bookSources),
                SettingsFanPillAction(id: "opds", title: "OPDS", systemImage: "books.vertical", route: .opds),
                SettingsFanPillAction(id: "api", title: "自有 API", systemImage: "network", isHighlighted: !apiConfig.baseURL.isEmpty, route: .customAPI)
            ]
        case .typography:
            return [
                SettingsFanPillAction(
                    id: "font",
                    title: "字体",
                    systemImage: "textformat.size",
                    customAction: { showTypographySheet = true }
                ),
                SettingsFanPillAction(
                    id: "eyecareToggle",
                    title: eyeCare.isEnabled ? "护眼开" : "护眼",
                    systemImage: "eye",
                    isHighlighted: eyeCare.isEnabled,
                    customAction: {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(AppMotion.snappy) {
                            eyeCare.isEnabled.toggle()
                        }
                    }
                ),
                SettingsFanPillAction(id: "rules", title: "规则", systemImage: "sparkles", route: .rulesHub)
            ]
        case .companion:
            return [
                SettingsFanPillAction(id: "tts", title: "听书语音", systemImage: "waveform", route: .ttsEngine),
                SettingsFanPillAction(id: "ai", title: "AI 伴读", systemImage: "sparkles", isHighlighted: aiCompanion.isConfigured, route: .aiCompanion),
                SettingsFanPillAction(id: "notes", title: "摘录本", systemImage: "highlighter", route: .notesLibrary)
            ]
        case .cloudSystem:
            return [
                SettingsFanPillAction(id: "sync", title: "云同步", systemImage: "icloud", isHighlighted: ThemeStoreClient.shared.hubUser != nil, route: .syncBackupHub),
                SettingsFanPillAction(id: "storage", title: "传书缓存", systemImage: "arrow.down.circle", route: .transferStorageHub),
                SettingsFanPillAction(
                    id: "privacy",
                    title: settings.appLockEnabled ? "隐私锁开" : "隐私锁",
                    systemImage: "lock",
                    isHighlighted: settings.appLockEnabled,
                    customAction: {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(AppMotion.snappy) {
                            settings.appLockEnabled.toggle()
                        }
                    }
                ),
                SettingsFanPillAction(id: "logs", title: "日志", systemImage: "waveform.path.ecg", isAlert: hasDiagnosticAlert, route: .diagnosticLogs)
            ]
        }
    }

    private func fanSecondaryRow(
        for module: SettingsFanModule,
        journalStrip: JournalStripSummary
    ) -> (title: String, badge: String, route: SettingsDetailRoute)? {
        switch module {
        case .appearance:
            return ("阅读手账", "今日 \(journalStrip.todayMinutes) 分钟", .readingStats)
        case .sources:
            return nil
        case .typography:
            let totalRules = enabledReplaceCount + highlightRuleStore.enabledCount
            return ("排版规则与净化", totalRules > 0 ? "\(totalRules) 项启用" : "语境精排", .rulesHub)
        case .companion:
            return ("阅读统计与年度报告", "连续 \(journalStrip.streakDays) 天", .readingStats)
        case .cloudSystem:
            return ("观页云空间直达", ThemeStoreClient.shared.hubUser != nil ? "已登录" : "登录同步", .cloudSpace)
        }
    }

    /// Clean consolidated sidebar used on iPad wide split-screen mode.
    private func settingsScrollStage(journalStrip: JournalStripSummary) -> some View {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                headerAndBentoSection(journalStrip: journalStrip, showBentoCards: trimmedQuery.isEmpty)
                if !trimmedQuery.isEmpty {
                    SettingsSearchResultsList(
                        query: trimmedQuery,
                        palette: palette,
                        onOpenTypographySheet: { showTypographySheet = true },
                        routeLink: { route, item in
                            settingsRouteLink(route) {
                                SettingsSearchHitRow(item: item, palette: palette)
                            }
                        }
                    )
                } else {
                    sourcesGroupSection
                    readingGroupSection
                    syncStorageGroupSection
                    privacyGroupSection
                    colophonSection
                }
            }
            .animation(AppMotion.snappy, value: settings.chapterPreloadCount)
            .animation(AppMotion.snappy, value: eyeCare.isEnabled)
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 96)
            .adaptiveCenteredContent(maxWidth: isSplitMode ? 400 : AdaptiveLayoutMetrics.centeredFormMaxWidth)
        }
    }

    private func headerAndBentoSection(journalStrip: JournalStripSummary, showBentoCards: Bool) -> AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 11) {
                // 1. Minimal Header + Quick Appearance Orb
                HStack(alignment: .center) {
                    Text("设置")
                        .font(.appTitle(size: 30, weight: .bold, palette: palette))
                        .foregroundStyle(palette.inkPrimary)

                    Spacer()

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            themeManager.appearanceMode = (colorScheme == .dark) ? .light : .dark
                        }
                    } label: {
                        Image(systemName: colorScheme == .dark ? "moon.stars.fill" : "sun.max.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 40, height: 40)
                            .liquidGlassSurface(palette, in: Circle(), interactive: true)
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.94))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Circle())
                    .contextMenu {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    themeManager.appearanceMode = mode
                                }
                            } label: {
                                if themeManager.appearanceMode == mode {
                                    Label(mode.displayName, systemImage: "checkmark")
                                } else {
                                    Text(mode.displayName)
                                }
                            }
                        }
                    }
                    .accessibilityLabel("切换浅色与深色模式")
                }
                .padding(.top, 4)

                SettingsInlineSearchBar(query: $searchQuery, palette: palette)

                if showBentoCards {
                // 2. Bento Top Strip: Reading Journal + 7-Day Mini Bar Chart (Direct to Stats)
                settingsRouteLink(.readingStats) {
                    HStack(spacing: 12) {
                        HStack(spacing: 6) {
                            Text("阅读手账")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.settingsTitleColor)
                            Text("·")
                                .foregroundStyle(palette.settingsSubtitleColor)
                            Text("今日 \(journalStrip.todayMinutes) 分钟")
                                .font(.subheadline.weight(.medium).monospacedDigit())
                                .foregroundStyle(palette.settingsTitleColor)
                            if journalStrip.streakDays > 0 {
                                Text("· 连续 \(journalStrip.streakDays) 天")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.settingsSubtitleColor)
                            }
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                        Spacer(minLength: 6)

                        mini7DayBarChart(points: journalStrip.last7DayPoints)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .groupedStudyCard(palette)
                }

                // 3. Unified Appearance & Theme Hero Card (consolidating Theme Studio, Asset Library & Launch Animations)
                settingsRouteLink(.themeStudio) {
                    themeBentoTile
                }
                }
            }
        )
    }

    // 4. Group 1: Book Sources & Interfaces
    private var sourcesGroupSection: AnyView {
        settingsGroupCard {
            settingsRouteLink(.bookSources) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsSources,
                    title: "开源书源 3.0",
                    badge: "\(enabledSourcesCount) 启用",
                    accentBadge: enabledSourcesCount > 0
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.customAPI) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsAPI,
                    title: "自有后端 API",
                    badge: apiConfig.baseURL.isEmpty ? "未配置" : "已连接",
                    accentBadge: !apiConfig.baseURL.isEmpty
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.opds) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsOPDS,
                    title: "私有书库 OPDS",
                    badge: "HTTPS"
                )
            }
        }
    }

    // 5. Group 2: Reading, TTS, AI & Notes
    private var readingGroupSection: AnyView {
        settingsGroupCard {
            Button {
                showTypographySheet = true
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsTypography,
                    title: "默认正文排版与翻页",
                    badge: "\(settings.activeFontDisplayName) \(Int(settings.fontSize))",
                    accentBadge: true
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
            .ipadHoverHighlight()

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.ipadLayout) {
                HStack(spacing: 12) {
                    Image(systemName: "ipad.landscape")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 32, height: 32)
                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text("iPad 大屏布局与交互")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.settingsTitleColor)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(settings.ipadNavigationStyle.displayName)
                        .font(.caption)
                        .foregroundStyle(palette.settingsSubtitleColor)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted.opacity(0.7))
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.eyeCare) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsEyeCare,
                    title: "护眼模式",
                    badge: eyeCare.statusBadgeText,
                    accentBadge: eyeCare.isEnabled
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.sceneAutomation) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsSceneAutomation,
                    title: "昼夜自动换肤与布局",
                    badge: SceneAutomationStore.shared.statusBadgeText,
                    accentBadge: SceneAutomationStore.shared.isEnabled
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.ttsEngine) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsTTS,
                    title: "听书引擎与 AI 语音",
                    badge: ttsPlayer.selectedVoiceDisplayName,
                    accentBadge: ttsPlayer.engineConfig.activeEngine != .system
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.aiCompanion) {
                let modelBadge = aiCompanion.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsAI,
                    title: "AI 伴读助手",
                    badge: aiCompanion.isConfigured ? (modelBadge.isEmpty ? "已配置" : modelBadge) : "未配置",
                    accentBadge: aiCompanion.isConfigured
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.rulesHub) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsReplace,
                    title: "排版规则与净化",
                    badge: "\(enabledReplaceCount + highlightRuleStore.enabledCount) 启用",
                    accentBadge: (enabledReplaceCount + highlightRuleStore.enabledCount) > 0
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.notesLibrary) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsNotes,
                    title: "书房摘录与划线本"
                )
            }
        }
    }

    // 6. Group 3: Sync, Transfer & Storage
    private var syncStorageGroupSection: AnyView {
        settingsGroupCard {
            settingsRouteLink(.cloudSpace) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsICloud,
                    title: "观页云空间",
                    badge: ThemeStoreClient.shared.hubUser != nil ? "已登录" : "跨端同步",
                    accentBadge: true
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.iCloudSync) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsICloud,
                    title: "iCloud 跨设备同步",
                    badge: CloudKitSyncService.shared.isEnabled ? "已开启" : "未开启",
                    accentBadge: CloudKitSyncService.shared.isEnabled
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.webDAV) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsWebDAV,
                    title: "WebDAV 云备份",
                    badge: "配置"
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.timeMachine) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsTimeMachine,
                    title: "本地备份与时光机",
                    badge: ".guanyebackup"
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.wifiTransfer) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsWiFi,
                    title: "局域网 Wi-Fi 传书",
                    badge: "开启",
                    accentBadge: true
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.offlineDownloads) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsDownloads,
                    title: "离线下载中心",
                    badge: "队列"
                )
            }

            Divider().opacity(0.28).padding(.leading, 44)

            Menu {
                ForEach(0...ReaderSettingsStore.maxChapterPreloadCount, id: \.self) { count in
                    Button {
                        settings.chapterPreloadCount = count
                    } label: {
                        if settings.chapterPreloadCount == count {
                            Label(Self.chapterCacheOptionTitle(count), systemImage: "checkmark")
                        } else {
                            Text(Self.chapterCacheOptionTitle(count))
                        }
                    }
                }
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsChapterCache,
                    title: "章节缓存",
                    badge: settings.chapterPreloadBadgeText,
                    accentBadge: settings.chapterPreloadCount > 0,
                    trailingIcon: "chevron.up.chevron.down",
                    insideMenu: true
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.cacheStorage) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsStorage,
                    title: "缓存与存储空间",
                    badge: ByteCountFormatter.string(fromByteCount: coverCacheBytes, countStyle: .file)
                )
            }
        }
    }

    // 8. Group 5: Privacy & Diagnostics
    private var privacyGroupSection: AnyView {
        settingsGroupCard {
            HStack(spacing: 12) {
                SettingsThemedIconBadge(slot: .settingsPrivacy, palette: palette)

                Text("书房隐私锁")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.settingsTitleColor)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Toggle("", isOn: Binding(
                    get: { settings.appLockEnabled },
                    set: { settings.appLockEnabled = $0 }
                ))
                .labelsHidden()
                .tint(palette.accent)
            }
            .frame(minHeight: 48)

            Divider().opacity(0.28).padding(.leading, 44)

            settingsRouteLink(.diagnosticLogs) {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsLogs,
                    title: "诊断与运行日志",
                    badge: hasDiagnosticAlert ? "有异常" : (detailedLoggingEnabled ? "详细" : "标准"),
                    accentBadge: !hasDiagnosticAlert && detailedLoggingEnabled,
                    destructiveBadge: hasDiagnosticAlert
                )
            }
        }
    }

    // 9. Minimal Colophon
    private var colophonSection: AnyView {
        AnyView(
            HStack(spacing: 4) {
                Text("观页")
                    .font(.appTitle(size: 12, weight: .semibold, palette: palette))
                    .foregroundStyle(palette.inkSecondary)
                Text("· v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.5")")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
        )
    }

    // MARK: - Bento Subviews

    private func mini7DayBarChart(points: [DailyReadingPoint]) -> some View {
        let peak = max(points.map(\.minutes).max() ?? 0, 1)

        return HStack(alignment: .bottom, spacing: 3.5) {
            ForEach(Array(points.enumerated()), id: \.offset) { idx, pt in
                let ratio = CGFloat(pt.minutes) / CGFloat(peak)
                let barHeight = max(4, ratio * 22)
                let isToday = (idx == points.count - 1)
                Capsule()
                    .fill(pt.minutes > 0 ? (isToday ? palette.accent : palette.accent.opacity(0.55)) : palette.inkMuted.opacity(0.24))
                    .frame(width: 4, height: barHeight)
            }
        }
        .frame(height: 24, alignment: .bottom)
    }

    private var themeBentoTile: some View {
        let pack = activePack
        let packPalette = palette
        let badgeFilename = pack.chrome.themeBadgeImageFilename?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasDedicatedBadge = (badgeFilename?.isEmpty == false)
        let bgFilename = pack.chrome.resolvedBackgroundImageFilename(isDark: colorScheme == .dark)

        return HStack(spacing: 14) {
            ZStack {
                LinearGradient(
                    colors: [
                        packPalette.canvasTop,
                        packPalette.accent.opacity(0.18),
                        packPalette.canvasBottom
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if hasDedicatedBadge, let badgeFilename {
                    SettingsThemeTileThumbnailView(
                        filename: badgeFilename,
                        assetStore: themeManager.assetStore,
                        cropAlignment: .center
                    ) {
                        themeFallbackPlanABadge(pack: pack, bgFilename: bgFilename, packPalette: packPalette)
                    }
                } else {
                    themeFallbackPlanABadge(pack: pack, bgFilename: bgFilename, packPalette: packPalette)
                }
            }
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 0.6)
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("外观与主题")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.settingsTitleColor)
                    Text(pack.name)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(palette.accent.opacity(0.14), in: Capsule())
                        .lineLimit(1)
                }
                Text(
                    themeManager.autoSwitchDayNightPacks
                    ? "日/夜双主题已启用 · 画布直改 · 素材与启动动画"
                    : "主题切换 · 画布直改 · 素材库与启动动画"
                )
                .font(.caption)
                .foregroundStyle(palette.settingsSubtitleColor)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.settingsSubtitleColor.opacity(0.8))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .groupedStudyCard(palette)
    }

    private func themeFallbackPlanABadge(
        pack: ThemePack,
        bgFilename: String?,
        packPalette: AppSkinPalette
    ) -> some View {
        ZStack {
            if let bgFilename, !bgFilename.isEmpty {
                SettingsThemeTileThumbnailView(
                    filename: bgFilename,
                    assetStore: themeManager.assetStore,
                    cropAlignment: .top
                ) {
                    Color.clear
                }
                .opacity(0.78)
            }

            ThemeSlotIconView(
                slot: .settingsTheme,
                size: 22,
                weight: .semibold,
                customImageSize: 34,
                explicitPack: pack
            )
            .foregroundStyle(packPalette.accent)
            .shadow(color: packPalette.canvasTop.opacity(0.65), radius: 3, y: 1)

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Circle()
                        .fill(packPalette.accent)
                        .frame(width: 6.5, height: 6.5)
                        .overlay(
                            Circle().strokeBorder(packPalette.cardSurface.opacity(0.9), lineWidth: 1)
                        )
                        .padding(5)
                }
            }
        }
    }

    private static func chapterCacheOptionTitle(_ count: Int) -> String {
        switch count {
        case 0: return "关闭（不自动预缓存）"
        case 2: return "缓存 2 章（默认）"
        case 3: return "缓存 3 章（流畅）"
        default: return "缓存 \(count) 章"
        }
    }

    private func settingsGroupCard<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> AnyView {
        AnyView(
            VStack(spacing: 0) {
                content()
            }
            .padding(.horizontal, 14)
            .groupedStudyCard(palette)
        )
    }
}

// MARK: - Compact Single-Line Settings Row (Zero Verbose Subtitles)

struct SettingsCompactRow: View {
    let palette: AppSkinPalette
    let icon: String
    let iconSlot: ThemeIconSlot?
    let title: String
    var badge: String? = nil
    var accentBadge: Bool = false
    var destructiveBadge: Bool = false
    var trailingIcon: String = "chevron.right"
    var insideMenu: Bool = false

    init(
        palette: AppSkinPalette,
        slot: ThemeIconSlot,
        title: String,
        badge: String? = nil,
        accentBadge: Bool = false,
        destructiveBadge: Bool = false,
        trailingIcon: String = "chevron.right",
        insideMenu: Bool = false
    ) {
        self.palette = palette
        self.icon = slot.defaultSymbol
        self.iconSlot = slot
        self.title = title
        self.badge = badge
        self.accentBadge = accentBadge
        self.destructiveBadge = destructiveBadge
        self.trailingIcon = trailingIcon
        self.insideMenu = insideMenu
    }

    init(
        palette: AppSkinPalette,
        systemImage: String,
        title: String,
        badge: String? = nil,
        accentBadge: Bool = false,
        destructiveBadge: Bool = false,
        trailingIcon: String = "chevron.right",
        insideMenu: Bool = false
    ) {
        self.palette = palette
        self.icon = systemImage
        self.iconSlot = nil
        self.title = title
        self.badge = badge
        self.accentBadge = accentBadge
        self.destructiveBadge = destructiveBadge
        self.trailingIcon = trailingIcon
        self.insideMenu = insideMenu
    }

    var body: some View {
        HStack(spacing: 12) {
            if let iconSlot {
                SettingsThemedIconBadge(slot: iconSlot, palette: palette, insideMenu: insideMenu)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 30, height: 30)
                    .liquidGlassSurface(
                        palette,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous),
                        tintOverride: palette.accent.opacity(0.12)
                    )
            }

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.settingsTitleColor)
                .lineLimit(1)

            Spacer(minLength: 8)

            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.caption.monospacedDigit().weight((accentBadge || destructiveBadge) ? .semibold : .regular))
                    .foregroundStyle(destructiveBadge ? palette.destructiveInk : (accentBadge ? palette.accent : palette.settingsSubtitleColor))
                    .lineLimit(1)
            }

            Image(systemName: trailingIcon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.settingsSubtitleColor.opacity(0.65))
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

/// Async thumbnail view for the Settings appearance hero tile; avoids synchronous 2048px disk decode in `View.body`.
private struct SettingsThemeTileThumbnailView<Placeholder: View>: View {
    let filename: String?
    let assetStore: ThemeAssetStore
    var cropAlignment: Alignment = .center
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var loadedImage: UIImage?
    @State private var loadedFilename: String = ""

    private var activeImage: UIImage? {
        guard let filename, !filename.isEmpty else { return nil }
        if loadedFilename == filename, let loadedImage {
            return loadedImage
        }
        return assetStore.cachedThumbnail(named: filename, maxPixelSize: 180)
    }

    var body: some View {
        Group {
            if let img = activeImage {
                GeometryReader { geo in
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height, alignment: cropAlignment)
                        .clipped()
                }
            } else {
                placeholder()
            }
        }
        .task(id: filename ?? "") {
            guard let filename, !filename.isEmpty else {
                loadedImage = nil
                loadedFilename = ""
                return
            }
            if let hit = assetStore.cachedThumbnail(named: filename, maxPixelSize: 180) {
                loadedImage = hit
                loadedFilename = filename
                return
            }
            let decoded = await ThemeAssetImagePipeline.shared.thumbnail(
                named: filename,
                maxPixelSize: 180,
                from: assetStore
            )
            guard !Task.isCancelled else { return }
            loadedImage = decoded
            loadedFilename = filename
        }
    }
}
