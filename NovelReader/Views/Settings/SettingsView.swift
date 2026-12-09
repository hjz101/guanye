import SwiftData
import SwiftUI

/// Plan 1 Settings Layout: Bento Dashboard (Journal 7-Day Mini Chart + Visual Theme & Asset Library Tiles)
/// followed by 3 ultra-clean single-line grouped lists.
struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Query private var bookSources: [BookSourceRecord]
    @Query private var replaceRules: [ReplaceRule]
    @State private var highlightRuleStore = HighlightRuleStore.shared
    @Query private var readingSessions: [ReadingSession]

    @State private var coverCacheBytes: Int64 = 0

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    private var sessionSnapshots: [ReadingSessionSnapshot] {
        readingSessions.map {
            ReadingSessionSnapshot(
                bookTitle: $0.bookTitle,
                dayKey: $0.dayKey,
                durationSeconds: $0.durationSeconds
            )
        }
    }

    private var todayMinutes: Int {
        ReadingStatsCalculator.todayMinutes(sessions: sessionSnapshots)
    }

    private var streakDays: Int {
        ReadingStatsCalculator.streakDays(sessions: sessionSnapshots)
    }

    private var last7DayPoints: [DailyReadingPoint] {
        ReadingStatsCalculator.last7Days(sessions: sessionSnapshots)
    }

    private var enabledSourcesCount: Int {
        bookSources.filter(\.enabled).count
    }

    private var enabledTextRulesCount: Int {
        replaceRules.filter(\.isEnabled).count + highlightRuleStore.enabledCount
    }

    private var libraryAssets: [ThemeLibraryAsset] {
        _ = themeManager.assetLibraryRevision
        return themeManager.assetStore.libraryAssets(kind: nil, includeBuiltInSVG: true)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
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
                                .frame(width: 40, height: 40)
                                .liquidGlassSurface(palette, in: Circle(), interactive: true)
                        }
                        .buttonStyle(.plain)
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

                    // 2. Bento Top Strip: Reading Journal + 7-Day Mini Bar Chart
                    NavigationLink {
                        SettingsJournalHubView()
                    } label: {
                        HStack(spacing: 12) {
                            HStack(spacing: 6) {
                                Text("阅读手账")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text("·")
                                    .foregroundStyle(palette.inkMuted)
                                Text("今日 \(todayMinutes) 分钟")
                                    .font(.subheadline.weight(.medium).monospacedDigit())
                                    .foregroundStyle(palette.inkPrimary)
                                if streakDays > 0 {
                                    Text("· 连续 \(streakDays) 天")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(palette.inkSecondary)
                                }
                            }
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                            Spacer(minLength: 6)

                            mini7DayBarChart
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                        .groupedStudyCard(palette)
                    }
                    .buttonStyle(.plain)

                    // 3. Bento 2-Column Visual Tiles: Appearance Theme + Asset Library
                    HStack(spacing: 12) {
                        NavigationLink {
                            ThemeStudioView()
                        } label: {
                            themeBentoTile
                        }
                        .buttonStyle(.plain)

                        NavigationLink {
                            ThemeAssetLibraryView()
                        } label: {
                            assetLibraryBentoTile
                        }
                        .buttonStyle(.plain)
                    }

                    // 4. Group 1: Book Sources & Interfaces (Single-Line Clean Rows)
                    settingsGroupSection("书源与接口") {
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
                        .buttonStyle(.plain)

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
                        .buttonStyle(.plain)

                        Divider().opacity(0.28).padding(.leading, 44)

                        NavigationLink {
                            OPDSCatalogListView()
                        } label: {
                            SettingsCompactRow(
                                palette: palette,
                                systemImage: "books.vertical.circle",
                                title: "私有书库 OPDS",
                                badge: "HTTPS"
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    // 5. Group 2: Reading & Text Rules
                    settingsGroupSection("阅读与规则") {
                        NavigationLink {
                            SettingsReadingHubView()
                        } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .readerTypography,
                                title: "排版 · 听书 · AI",
                                badge: "\(settings.activeFontDisplayName) \(Int(settings.fontSize))"
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.28).padding(.leading, 44)

                        NavigationLink {
                            SettingsTextRulesHubView()
                        } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsReplace,
                                title: "净化与高亮规则",
                                badge: "\(enabledTextRulesCount) 条",
                                accentBadge: enabledTextRulesCount > 0
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    // 6. Group 3: Data & System
                    settingsGroupSection("数据与系统") {
                        NavigationLink {
                            SettingsSyncHubView()
                        } label: {
                            SettingsCompactRow(
                                palette: palette,
                                slot: .settingsWebDAV,
                                title: "WebDAV 与 Wi-Fi 传书",
                                badge: "同步"
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.28).padding(.leading, 44)

                        NavigationLink {
                            SettingsDataHubView()
                        } label: {
                            SettingsCompactRow(
                                palette: palette,
                                systemImage: "internaldrive",
                                title: "离线缓存与隐私日志",
                                badge: ByteCountFormatter.string(fromByteCount: coverCacheBytes, countStyle: .file)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    // 7. Minimal Colophon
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
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 36)
            }
            .trackDockScrollCollapse()
            .groupedStudyCanvas(palette)
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                coverCacheBytes = CoverImageCache.shared.diskCacheSizeBytes() + AudioEpisodeCache.shared.diskCacheSizeBytes()
            }
        }
    }

    // MARK: - Bento Subviews

    private var mini7DayBarChart: some View {
        let points = last7DayPoints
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
        let packPalette = AppSkinPalette.palette(for: pack, colorScheme: colorScheme)
        let bgFilename = pack.chrome.resolvedBackgroundImageFilename(isDark: colorScheme == .dark)

        return VStack(alignment: .leading, spacing: 10) {
            Text("外观与主题")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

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
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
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

    private var assetLibraryBentoTile: some View {
        let assets = libraryAssets
        let wallpapers = assets.filter { $0.kind == .wallpaper }
        let icons = assets.filter { $0.kind == .icon }
        let firstSVG = assets.first(where: { $0.kind == .svg })?.svgContent

        return VStack(alignment: .leading, spacing: 10) {
            Text("主题素材库")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            HStack(spacing: 6) {
                // Slot 1: Wallpaper thumbnail or placeholder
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

                // Slot 2: Custom icon or SVG vector preview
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

    private func settingsGroupSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.inkMuted)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                content()
            }
            .padding(.horizontal, 14)
            .groupedStudyCard(palette)
        }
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

    init(
        palette: AppSkinPalette,
        slot: ThemeIconSlot,
        title: String,
        badge: String? = nil,
        accentBadge: Bool = false
    ) {
        self.palette = palette
        self.icon = slot.defaultSymbol
        self.iconSlot = slot
        self.title = title
        self.badge = badge
        self.accentBadge = accentBadge
    }

    init(
        palette: AppSkinPalette,
        systemImage: String,
        title: String,
        badge: String? = nil,
        accentBadge: Bool = false
    ) {
        self.palette = palette
        self.icon = systemImage
        self.iconSlot = nil
        self.title = title
        self.badge = badge
        self.accentBadge = accentBadge
    }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let iconSlot {
                    ThemeSlotIconView(slot: iconSlot, size: 14, weight: .semibold)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                }
            }
            .foregroundStyle(palette.accent)
            .frame(width: 30, height: 30)
            .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(1)

            Spacer(minLength: 8)

            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.caption.monospacedDigit().weight(accentBadge ? .semibold : .regular))
                    .foregroundStyle(accentBadge ? palette.accent : palette.inkSecondary)
                    .lineLimit(1)
            }

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.inkMuted.opacity(0.8))
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}
