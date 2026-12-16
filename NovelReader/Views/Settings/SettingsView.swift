import SwiftData
import SwiftUI

/// Plan 1 Settings Layout: Bento Dashboard (Journal 7-Day Mini Chart + Visual Theme & Asset Library Tiles)
/// followed by direct Level-1 single-line grouped entries (zero Level-2 middlemen).
struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer
    @State private var eyeCare = EyeCareSettingsStore.shared
    @State private var launchAnimationStore = LaunchAnimationStore.shared
    @Query private var bookSources: [BookSourceRecord]
    @Query private var replaceRules: [ReplaceRule]
    @Query private var readingSessions: [ReadingSession]

    private struct JournalStripSummary {
        let signature: String
        let todayMinutes: Int
        let streakDays: Int
        let last7DayPoints: [DailyReadingPoint]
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

    private var libraryAssets: [ThemeLibraryAsset] {
        _ = themeManager.assetLibraryRevision
        return themeManager.assetStore.libraryAssets(kind: nil, includeBuiltInSVG: true)
    }

    var body: some View {
        let stripSig = journalStripSignature
        let journalStrip = (cachedJournalStrip?.signature == stripSig ? cachedJournalStrip : nil)
            ?? computeJournalStrip(signature: stripSig)

        NavigationStack {
            AnyView(settingsScrollStage(journalStrip: journalStrip))
                .trackDockScrollCollapse()
                .groupedStudyCanvas(palette)
                .toolbar(.hidden, for: .navigationBar)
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
        }
    }

    private func settingsScrollStage(journalStrip: JournalStripSummary) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                headerAndBentoSection(journalStrip: journalStrip)
                sourcesGroupSection
                readingGroupSection
                rulesGroupSection
                syncStorageGroupSection
                privacyGroupSection
                colophonSection
            }
            .animation(AppMotion.snappy, value: settings.chapterPreloadCount)
            .animation(AppMotion.snappy, value: eyeCare.isEnabled)
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
    }

    private func headerAndBentoSection(journalStrip: JournalStripSummary) -> AnyView {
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
                                themeManager.appearanceMode = mode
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

                // 2. Bento Top Strip: Reading Journal + 7-Day Mini Bar Chart (Direct to Stats)
                NavigationLink {
                    ReadingStatsView()
                } label: {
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
                .buttonStyle(StudyCardPressStyle(pressedScale: 0.98))

                // 3. Bento 2-Column Visual Tiles: Appearance Theme + Asset Library
                HStack(spacing: 12) {
                    NavigationLink {
                        ThemeStudioView()
                    } label: {
                        themeBentoTile
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))

                    NavigationLink {
                        ThemeAssetLibraryView()
                    } label: {
                        assetLibraryBentoTile
                    }
                    .buttonStyle(StudyCardPressStyle(pressedScale: 0.975))
                }
            }
        )
    }

    // 4. Group 1: Book Sources & Interfaces
    private var sourcesGroupSection: AnyView {
        settingsGroupCard {
            NavigationLink {
                BookSourceManagerView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsSources,
                    title: "开源书源 3.0",
                    badge: "\(enabledSourcesCount) 启用",
                    accentBadge: enabledSourcesCount > 0
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                CustomAPISettingsView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsAPI,
                    title: "自有后端 API",
                    badge: apiConfig.baseURL.isEmpty ? "未配置" : "已连接",
                    accentBadge: !apiConfig.baseURL.isEmpty
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                OPDSCatalogListView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsOPDS,
                    title: "私有书库 OPDS",
                    badge: "HTTPS"
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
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

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                EyeCareSettingsView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsEyeCare,
                    title: "护眼模式",
                    badge: eyeCare.statusBadgeText,
                    accentBadge: eyeCare.isEnabled
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                SceneAutomationSettingsView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    systemImage: "sun.and.horizon.fill",
                    title: "昼夜自动换肤与布局",
                    badge: SceneAutomationStore.shared.statusBadgeText,
                    accentBadge: SceneAutomationStore.shared.isEnabled
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                LaunchAnimationSettingsView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsLaunchAnimation,
                    title: "启动与加载动画",
                    badge: launchAnimationStore.statusBadgeText(forThemePackID: activePack.id),
                    accentBadge: launchAnimationStore.isEnabled
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                TTSEngineConfigView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsTTS,
                    title: "听书引擎与 AI 语音",
                    badge: ttsPlayer.selectedVoiceDisplayName,
                    accentBadge: ttsPlayer.engineConfig.activeEngine != .system
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                AICompanionSettingsView()
            } label: {
                let modelBadge = aiCompanion.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsAI,
                    title: "AI 伴读助手",
                    badge: aiCompanion.isConfigured ? (modelBadge.isEmpty ? "已配置" : modelBadge) : "未配置",
                    accentBadge: aiCompanion.isConfigured
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                ReadingNotesLibraryView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsNotes,
                    title: "书房摘录与划线本"
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
        }
    }

    // 6. Group 3: Text Rules
    private var rulesGroupSection: AnyView {
        settingsGroupCard {
            NavigationLink {
                ReplaceRulesView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsReplace,
                    title: "正文净化规则",
                    badge: "\(enabledReplaceCount) 启用",
                    accentBadge: enabledReplaceCount > 0
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                HighlightRulesView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsHighlight,
                    title: "正文高亮规则",
                    badge: "\(highlightRuleStore.enabledCount) 启用",
                    accentBadge: highlightRuleStore.enabledCount > 0
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                ContextualTypesettingView()
            } label: {
                let readerPaper = themeManager.effectiveReaderPack(for: settings.effectiveIsDark ? .dark : .light).readerPaper
                let activeCount = contextualTypesettingStore.enabledFeatureCount(themePaper: readerPaper)
                SettingsCompactRow(
                    palette: palette,
                    systemImage: "sparkles.rectangle.stack",
                    title: "语境排版",
                    badge: contextualTypesettingStore.statusBadgeText(themePaper: readerPaper),
                    accentBadge: activeCount > 0
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                WebNovelSmartFormatSettingsView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    systemImage: "text.alignleft",
                    title: "网文智能排版净化",
                    badge: WebNovelSmartFormatStore.shared.statusBadgeText,
                    accentBadge: WebNovelSmartFormatStore.shared.isEnabled
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
        }
    }

    // 7. Group 4: Sync, Transfer & Storage
    private var syncStorageGroupSection: AnyView {
        settingsGroupCard {
            NavigationLink {
                CloudKitSyncSettingsView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    systemImage: "icloud.fill",
                    title: "iCloud 跨设备同步",
                    badge: CloudKitSyncService.shared.isEnabled ? "已开启" : "未开启",
                    accentBadge: CloudKitSyncService.shared.isEnabled
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                WebDAVSettingsView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsWebDAV,
                    title: "WebDAV 云备份",
                    badge: "配置"
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                WiFiTransferView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsWiFi,
                    title: "局域网 Wi-Fi 传书",
                    badge: "开启",
                    accentBadge: true
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                OfflineDownloadCenterView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsDownloads,
                    title: "离线下载中心",
                    badge: "队列"
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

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

            NavigationLink {
                CacheStorageView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsStorage,
                    title: "缓存与存储空间",
                    badge: ByteCountFormatter.string(fromByteCount: coverCacheBytes, countStyle: .file)
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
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

            NavigationLink {
                DiagnosticLogsView()
            } label: {
                SettingsCompactRow(
                    palette: palette,
                    slot: .settingsLogs,
                    title: "诊断与运行日志",
                    badge: hasDiagnosticAlert ? "有异常" : (detailedLoggingEnabled ? "详细" : "标准"),
                    accentBadge: !hasDiagnosticAlert && detailedLoggingEnabled,
                    destructiveBadge: hasDiagnosticAlert
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
        }
    }

    // 9. Minimal Colophon
    private var colophonSection: AnyView {
        AnyView(
            HStack(spacing: 4) {
                Text("观页")
                    .font(.appTitle(size: 12, weight: .semibold, palette: palette))
                    .foregroundStyle(palette.inkSecondary)
                Text("· v0.2.0")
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
        let bgFilename = pack.chrome.resolvedBackgroundImageFilename(isDark: colorScheme == .dark)

        return VStack(alignment: .leading, spacing: 10) {
            Text("外观与主题")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.settingsTitleColor)

            ZStack {
                LinearGradient(
                    colors: [
                        packPalette.accent.opacity(0.75),
                        packPalette.canvasTop,
                        packPalette.accent.opacity(0.35)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                if let img = themeManager.assetStore.image(named: bgFilename) {
                    GeometryReader { geo in
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                }
            }
            .frame(height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: 0.6)
            )

            HStack {
                Text(pack.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.settingsSubtitleColor)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.settingsSubtitleColor.opacity(0.8))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .groupedStudyCard(palette)
    }

    private var assetLibraryBentoTile: some View {
        let assets = libraryAssets
        let wallpapers = assets.filter { $0.kind == .wallpaper || $0.kind == .texture }
        let icons = assets.filter { $0.kind == .icon }
        let firstSVG = assets.first(where: { $0.kind == .svg })?.svgContent

        return VStack(alignment: .leading, spacing: 10) {
            Text("主题素材库")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.settingsTitleColor)

            HStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.accent.opacity(0.14))
                    if let wp = wallpapers.first, let img = themeManager.assetStore.image(named: wp.filename) {
                        GeometryReader { geo in
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        }
                    } else {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(palette.cardBorder, lineWidth: 0.6)
                )

                VStack(spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(palette.cardElevated)
                        if let icon = icons.first, let img = themeManager.assetStore.image(named: icon.filename) {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 18, height: 18)
                        } else {
                            Image(systemName: "app.grid")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: 0.5)
                    )

                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(palette.cardElevated)
                        if let firstSVG {
                            ThemeLibrarySVGPreview(svgXML: firstSVG, palette: palette, size: CGSize(width: 36, height: 16))
                        } else {
                            Image(systemName: "scribble.variable")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.inkSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(palette.cardBorder, lineWidth: 0.5)
                    )
                }
                .frame(width: 46, height: 60)
            }

            HStack {
                Text("\(assets.count) 项")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.inkMuted.opacity(0.8))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .groupedStudyCard(palette)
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

private struct SettingsCompactRow: View {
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
