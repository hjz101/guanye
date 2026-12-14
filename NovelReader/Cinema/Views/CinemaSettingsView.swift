import SwiftUI
import UIKit

/// Cinema Workspace Tab 4: 「影院设置」 (mirrors SettingsView).
/// Surfaces JS video plugin management, TMDB & Douban ranking settings, playback preferences,
/// workspace mode switch, and shared appearance/eye-care/privacy controls.
struct CinemaSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @State private var store = CinemaStore.shared
    @State private var workspace = AppWorkspaceStore.shared
    @State private var eyeCare = EyeCareSettingsStore.shared
    @State private var showTMDBSheet = false
    @State private var showClearHistoryConfirm = false

    private let playbackRates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    headerBar
                    watchJournalStrip
                    sourcesGroup
                    playbackGroup
                    sharedAppearanceGroup
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 104)
            }
            .trackDockScrollCollapse()
            .groupedStudyCanvas(palette)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showTMDBSheet) {
                tmdbConfigSheet
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
            .alert("清空观影手账与播放历史？", isPresented: $showClearHistoryConfirm) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    store.clearWatchHistory()
                }
            } message: {
                Text("不会删除已收藏的片单与已导入的 JS 插件，仅清空观看进度与时长记录。")
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center) {
            Text("影院设置")
                .font(.appTitle(size: 30, weight: .bold, palette: palette))
                .foregroundStyle(palette.inkPrimary)

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    workspace.mode = .reading
                }
            } label: {
                Label("切回阅读", systemImage: "books.vertical")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)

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
        }
        .padding(.top, 4)
    }

    // MARK: - Watch Journal Mini Strip

    private var watchJournalStrip: some View {
        let points = store.last7DaysPoints
        let peak = max(1, points.map(\.minutes).max() ?? 1)

        return HStack(spacing: 12) {
            HStack(spacing: 6) {
                Text("观影手账")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.settingsTitleColor)
                Text("·")
                    .foregroundStyle(palette.settingsSubtitleColor)
                Text("今日 \(store.todayWatchMinutes) 分钟")
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(palette.settingsTitleColor)
            }
            Spacer(minLength: 6)
            HStack(alignment: .bottom, spacing: 3.5) {
                ForEach(Array(points.enumerated()), id: \.offset) { idx, pt in
                    let h = max(4, CGFloat(pt.minutes) / CGFloat(peak) * 22)
                    let isToday = idx == points.count - 1
                    Capsule()
                        .fill(pt.minutes > 0 ? (isToday ? palette.accent : palette.accent.opacity(0.55)) : palette.inkMuted.opacity(0.24))
                        .frame(width: 4, height: h)
                }
            }
            .frame(height: 24, alignment: .bottom)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .groupedStudyCard(palette)
    }

    // MARK: - Group 1: JS Plugins & Rankings

    private var sourcesGroup: some View {
        settingsCard {
            NavigationLink {
                CinemaPluginManagerView()
            } label: {
                rowView(
                    icon: "puzzlepiece.extension.fill",
                    title: "JS 影视插件管理",
                    badge: "\(store.enabledPlugins.count) 启用",
                    accentBadge: !store.enabledPlugins.isEmpty
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            Button {
                showTMDBSheet = true
            } label: {
                rowView(
                    icon: "globe.asia.australia.fill",
                    title: "TMDB 排行榜与元数据",
                    badge: store.tmdbConfig.isConfigured ? "已配置" : "未配置",
                    accentBadge: store.tmdbConfig.isConfigured
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            rowView(
                icon: "sparkles",
                title: "豆瓣影视排行榜",
                badge: "免密钥已启用",
                accentBadge: true,
                showChevron: false
            )
        }
    }

    // MARK: - Group 2: Playback & Workspace

    private var playbackGroup: some View {
        settingsCard {
            Menu {
                ForEach(playbackRates, id: \.self) { rate in
                    Button {
                        store.defaultPlaybackRate = rate
                    } label: {
                        HStack {
                            Text(String(format: "%.2g×", rate))
                            if abs(store.defaultPlaybackRate - rate) < 0.01 {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                rowView(
                    icon: "gauge.with.needle.fill",
                    title: "默认播放倍速",
                    badge: String(format: "%.2g×", store.defaultPlaybackRate),
                    accentBadge: abs(store.defaultPlaybackRate - 1.0) > 0.01
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            toggleRow(
                icon: "forward.end.fill",
                title: "自动连播下一集",
                isOn: Binding(
                    get: { store.autoPlayNextEpisode },
                    set: { store.autoPlayNextEpisode = $0 }
                )
            )

            Divider().opacity(0.28).padding(.leading, 44)

            toggleRow(
                icon: "books.vertical.fill",
                title: "冷启动默认进入阅读模式",
                isOn: Binding(
                    get: { workspace.resetToReadingOnColdLaunch },
                    set: { workspace.resetToReadingOnColdLaunch = $0 }
                )
            )

            Divider().opacity(0.28).padding(.leading, 44)

            Button {
                showClearHistoryConfirm = true
            } label: {
                rowView(
                    icon: "trash.fill",
                    title: "清空观影进度与时长记录",
                    badge: "\(store.watchSessions.count) 条",
                    accentBadge: false
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))
        }
    }

    // MARK: - Group 3: Shared Appearance & Privacy

    private var sharedAppearanceGroup: some View {
        settingsCard {
            NavigationLink {
                ThemeStudioView()
            } label: {
                rowView(
                    icon: "paintpalette.fill",
                    title: "外观与主题（全局共享）",
                    badge: themeManager.effectivePack(for: colorScheme).name
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            NavigationLink {
                EyeCareSettingsView()
            } label: {
                rowView(
                    icon: "eye.fill",
                    title: "护眼模式",
                    badge: eyeCare.statusBadgeText,
                    accentBadge: eyeCare.isEnabled
                )
            }
            .buttonStyle(StudyCardPressStyle(pressedScale: 0.988))

            Divider().opacity(0.28).padding(.leading, 44)

            toggleRow(
                icon: "lock.shield.fill",
                title: "应用隐私锁（双系统共用）",
                isOn: Binding(
                    get: { settings.appLockEnabled },
                    set: { settings.appLockEnabled = $0 }
                )
            )
        }
    }

    // MARK: - TMDB Config Sheet

    private var tmdbConfigSheet: some View {
        NavigationStack {
            Form {
                Section("API 凭证") {
                    SecureField("TMDB API Key 或 Read Access Token", text: Binding(
                        get: { store.tmdbAPIKey },
                        set: { store.tmdbAPIKey = $0 }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }
                Section("接口与图片代理（可选）") {
                    TextField("API 地址", text: Binding(
                        get: { store.tmdbBaseURL },
                        set: { store.tmdbBaseURL = $0 }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                    TextField("海报图片前缀", text: Binding(
                        get: { store.tmdbImageBaseURL },
                        set: { store.tmdbImageBaseURL = $0 }
                    ))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }
                Section {
                    Button("恢复默认官方地址") {
                        store.tmdbBaseURL = "https://api.themoviedb.org/3"
                        store.tmdbImageBaseURL = "https://image.tmdb.org/t/p/w500"
                    }
                }
            }
            .navigationTitle("TMDB 配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showTMDBSheet = false }
                }
            }
        }
    }

    // MARK: - Row Builders

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .padding(.horizontal, 14)
        .groupedStudyCard(palette)
    }

    private func rowView(
        icon: String,
        title: String,
        badge: String? = nil,
        accentBadge: Bool = false,
        showChevron: Bool = true
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 30, height: 30)
                .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.settingsTitleColor)
                .lineLimit(1)

            Spacer(minLength: 8)

            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.caption.monospacedDigit().weight(accentBadge ? .semibold : .regular))
                    .foregroundStyle(accentBadge ? palette.accent : palette.settingsSubtitleColor)
                    .lineLimit(1)
            }

            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.settingsSubtitleColor.opacity(0.65))
            }
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func toggleRow(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 30, height: 30)
                .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.settingsTitleColor)
                .lineLimit(1)

            Spacer(minLength: 8)

            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(palette.accent)
        }
        .frame(minHeight: 48)
    }
}
