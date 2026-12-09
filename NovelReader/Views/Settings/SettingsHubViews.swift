import SwiftData
import SwiftUI

// MARK: - Shared Clean Grouped Row Building Block

struct SettingsHubRow: View {
    let palette: AppSkinPalette
    let icon: String
    let iconSlot: ThemeIconSlot?
    let title: String
    let subtitle: String
    var badge: String? = nil
    var accentBadge: Bool = false

    init(
        palette: AppSkinPalette,
        slot: ThemeIconSlot,
        title: String,
        subtitle: String,
        badge: String? = nil,
        accentBadge: Bool = false
    ) {
        self.palette = palette
        self.icon = slot.defaultSymbol
        self.iconSlot = slot
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.accentBadge = accentBadge
    }

    init(
        palette: AppSkinPalette,
        systemImage: String,
        title: String,
        subtitle: String,
        badge: String? = nil,
        accentBadge: Bool = false
    ) {
        self.palette = palette
        self.icon = systemImage
        self.iconSlot = nil
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.accentBadge = accentBadge
    }

    var body: some View {
        HStack(spacing: 13) {
            Group {
                if let iconSlot {
                    ThemeSlotIconView(slot: iconSlot, size: 15, weight: .semibold)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                }
            }
            .foregroundStyle(palette.accent)
            .frame(width: 34, height: 34)
            .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }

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
        .padding(.vertical, palette.listDensity.rowVerticalPadding)
        .contentShape(Rectangle())
    }
}

// MARK: - Level 2 Hub 1: Appearance & Expanded Custom Theme

struct SettingsAppearanceHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Appearance Mode (System / Light / Dark)
                VStack(alignment: .leading, spacing: 10) {
                    sectionLabel("外观模式")
                    Picker("外观模式", selection: Binding(
                        get: { themeManager.appearanceMode },
                        set: { themeManager.appearanceMode = $0 }
                    )) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Text(mode.shortName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(14)
                    .groupedStudyCard(palette)
                }

                // Quick Core Skins Grid
                VStack(alignment: .leading, spacing: 10) {
                    sectionLabel("快捷视觉风格")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(AppSkinKind.allCases) { skin in
                            let preview = AppSkinPalette.palette(for: skin, colorScheme: colorScheme)
                            let skinPackID = ThemePack.builtInID(for: skin)
                            let isSelected = (themeManager.effectivePack(for: colorScheme).id == skinPackID)
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    settings.appSkin = skin
                                    if themeManager.autoSwitchDayNightPacks {
                                        if colorScheme == .dark {
                                            themeManager.nightPackID = skinPackID
                                        } else {
                                            themeManager.dayPackID = skinPackID
                                        }
                                    }
                                    themeManager.selectBuiltInSkin(skin)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 0) {
                                        preview.accent
                                        preview.cardElevated
                                        preview.canvasTop
                                    }
                                    .frame(height: 8)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().strokeBorder(preview.cardBorder, lineWidth: 0.5))

                                    HStack {
                                        Text(skin.displayName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(preview.inkPrimary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        if isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(preview.accent)
                                        }
                                    }
                                    Text(skin.tagline)
                                        .font(.caption2)
                                        .foregroundStyle(preview.inkMuted)
                                        .lineLimit(1)
                                }
                                .padding(13)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(preview.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(isSelected ? preview.accent : preview.cardBorder, lineWidth: isSelected ? 1.8 : 0.7)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Bottom Tab Bar Mode (3+1 vs 4+1)
                VStack(alignment: .leading, spacing: 10) {
                    sectionLabel("底部导航栏")
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("4+1 模式（显示阅读手账）")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                            Text(settings.tabBarFourPlusOneEnabled
                                 ? "底栏显示 书架 · 发现 · 手账 · 设置 + 搜索"
                                 : "当前为 3+1 模式（书架 · 发现 · 设置 + 搜索）")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { settings.tabBarFourPlusOneEnabled },
                            set: { settings.tabBarFourPlusOneEnabled = $0 }
                        ))
                        .labelsHidden()
                        .tint(palette.accent)
                    }
                    .padding(14)
                    .groupedStudyCard(palette)
                }

                // Expanded Custom Theme Studio Entry
                VStack(alignment: .leading, spacing: 10) {
                    sectionLabel("深度自定义")
                    VStack(spacing: 0) {
                        NavigationLink {
                            ThemeStudioView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .settingsTheme,
                                title: "主题工坊与自定义主题",
                                subtitle: "液态玻璃材质、浅深双壁纸、页眉页脚与 28 图标",
                                badge: themeManager.effectivePack(for: colorScheme).name,
                                accentBadge: true
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .groupedStudyCard(palette)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("外观与自定义主题")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.footnote.weight(.medium))
            .foregroundStyle(palette.inkMuted)
            .padding(.horizontal, 6)
    }
}

// MARK: - Level 2 Hub 2: Reading, TTS & AI Companion

struct SettingsReadingHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer

    @State private var showTypographySheet = false
    @State private var aiCompanion = AIReadingCompanionStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 0) {
                    Button {
                        showTypographySheet = true
                    } label: {
                        SettingsHubRow(
                            palette: palette,
                            slot: .readerTypography,
                            title: "默认正文排版与翻页",
                            subtitle: "\(settings.activeFontDisplayName) · \(Int(settings.fontSize))pt · \(settings.pageTurnMode.displayName)",
                            badge: "定制",
                            accentBadge: true
                        )
                    }
                    .buttonStyle(.plain)

                    Divider().opacity(0.3).padding(.leading, 47)

                    NavigationLink {
                        TTSEngineConfigView()
                    } label: {
                        SettingsHubRow(
                            palette: palette,
                            slot: .readerTTS,
                            title: "听书引擎与 AI 语音",
                            subtitle: ttsPlayer.engineConfig.activeEngine.tagline,
                            badge: ttsPlayer.selectedVoiceDisplayName,
                            accentBadge: ttsPlayer.engineConfig.activeEngine != .system
                        )
                    }
                    .buttonStyle(.plain)

                    Divider().opacity(0.3).padding(.leading, 47)

                    NavigationLink {
                        AICompanionSettingsView()
                    } label: {
                        let modelBadge = aiCompanion.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
                        SettingsHubRow(
                            palette: palette,
                            slot: .readerAI,
                            title: "AI 伴读助手",
                            subtitle: aiCompanion.isConfigured ? "前情提要、人物速查与本章精要" : "配置 OpenAI 兼容接口",
                            badge: aiCompanion.isConfigured ? (modelBadge.isEmpty ? "已配置" : modelBadge) : "未配置",
                            accentBadge: aiCompanion.isConfigured
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .groupedStudyCard(palette)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("阅读、听书与 AI")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .sheet(isPresented: $showTypographySheet) {
            ReaderSettingsSheet(showHeaderPreview: true) {}
                .presentationDetents([.height(486), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
    }
}

// MARK: - Level 2 Hub 3: Content Sources & Text Rules

struct SettingsSourcesHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Query private var bookSources: [BookSourceRecord]
    @Query private var replaceRules: [ReplaceRule]

    @State private var highlightRuleStore = HighlightRuleStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        let enabledSources = bookSources.filter(\.enabled).count
        let enabledReplace = replaceRules.filter(\.isEnabled).count

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("书源与书库接口")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        NavigationLink {
                            BookSourceManagerView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .settingsSources,
                                title: "开源书源 3.0",
                                subtitle: "书源导入、登录配置与单源调试",
                                badge: "\(enabledSources) 启用",
                                accentBadge: enabledSources > 0
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.3).padding(.leading, 47)

                        NavigationLink {
                            CustomAPISettingsView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .settingsAPI,
                                title: "自有后端 API",
                                subtitle: apiConfig.baseURL.isEmpty ? "尚未填写接口地址" : apiConfig.baseURL,
                                badge: apiConfig.baseURL.isEmpty ? "未配置" : "已连接"
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.3).padding(.leading, 47)

                        NavigationLink {
                            OPDSCatalogListView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                systemImage: "books.vertical.circle",
                                title: "私有书库 OPDS",
                                subtitle: "Calibre-Web / Komga / Kavita 直连",
                                badge: "HTTPS"
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .groupedStudyCard(palette)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("正文规则")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        NavigationLink {
                            ReplaceRulesView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .settingsReplace,
                                title: "正文净化规则",
                                subtitle: "正则过滤广告与错乱水印",
                                badge: "\(enabledReplace) 启用"
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.3).padding(.leading, 47)

                        NavigationLink {
                            HighlightRulesView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .readerHighlight,
                                title: "正文高亮规则",
                                subtitle: "关键词、人名、对话与正则自动高亮",
                                badge: "\(highlightRuleStore.enabledCount) 启用",
                                accentBadge: highlightRuleStore.enabledCount > 0
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .groupedStudyCard(palette)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("内容源与净化规则")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
    }
}

// MARK: - Level 2 Hub 4: Sync, Storage, Privacy & Diagnostics

struct SettingsDataHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @State private var coverCacheBytes: Int64 = 0
    @State private var detailedLoggingEnabled = AppDiagnosticLog.shared.isDetailedLoggingEnabled

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("同步与传书")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        NavigationLink {
                            WebDAVSettingsView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .settingsWebDAV,
                                title: "WebDAV 云备份",
                                subtitle: "坚果云 / NAS 进度与书源同步",
                                badge: "配置"
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.3).padding(.leading, 47)

                        NavigationLink {
                            WiFiTransferView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .settingsWiFi,
                                title: "局域网 Wi-Fi 传书",
                                subtitle: "拖拽导入书籍、书源、字体与主题包",
                                badge: "开启",
                                accentBadge: true
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.3).padding(.leading, 47)

                        NavigationLink {
                            OfflineDownloadCenterView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                systemImage: "arrow.down.circle",
                                title: "离线下载中心",
                                subtitle: "章节 / 漫画 / 有声书统一排队",
                                badge: "离线"
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.3).padding(.leading, 47)

                        NavigationLink {
                            CacheStorageView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                systemImage: "internaldrive",
                                title: "缓存与存储空间",
                                subtitle: "查看并清理封面与离线章节缓存",
                                badge: ByteCountFormatter.string(fromByteCount: coverCacheBytes, countStyle: .file)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .groupedStudyCard(palette)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("隐私与诊断")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        HStack(spacing: 13) {
                            ThemeSlotIconView(slot: .settingsPrivacy, size: 15, weight: .semibold)
                                .foregroundStyle(palette.accent)
                                .frame(width: 34, height: 34)
                                .background(palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text("书房隐私锁")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.inkPrimary)
                                Text("返回前台时使用 Face ID / 密码解锁")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkMuted)
                            }

                            Spacer()

                            Toggle("", isOn: Binding(
                                get: { settings.appLockEnabled },
                                set: { settings.appLockEnabled = $0 }
                            ))
                            .labelsHidden()
                            .tint(palette.accent)
                        }
                        .padding(.vertical, palette.listDensity.rowVerticalPadding)

                        Divider().opacity(0.3).padding(.leading, 47)

                        NavigationLink {
                            DiagnosticLogsView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .settingsLogs,
                                title: "诊断与运行日志",
                                subtitle: "查看、导出日志或开关持续详细日志",
                                badge: detailedLoggingEnabled ? "详细" : "标准",
                                accentBadge: detailedLoggingEnabled
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .groupedStudyCard(palette)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("同步、缓存与诊断")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onAppear {
            coverCacheBytes = CoverImageCache.shared.diskCacheSizeBytes() + AudioEpisodeCache.shared.diskCacheSizeBytes()
            detailedLoggingEnabled = AppDiagnosticLog.shared.isDetailedLoggingEnabled
        }
    }
}

// MARK: - Level 2 Hub 5: Reading Journal & Notes

struct SettingsJournalHubView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 0) {
                    NavigationLink {
                        ReadingStatsView()
                    } label: {
                        SettingsHubRow(
                            palette: palette,
                            slot: .bookshelfStats,
                            title: "阅读统计与目标",
                            subtitle: "每日打卡、日历足迹与月度阅读报告"
                        )
                    }
                    .buttonStyle(.plain)

                    Divider().opacity(0.3).padding(.leading, 47)

                    NavigationLink {
                        ReadingNotesLibraryView()
                    } label: {
                        SettingsHubRow(
                            palette: palette,
                            systemImage: "quote.opening",
                            title: "书房摘录与划线本",
                            subtitle: "汇总全部高亮划线、批注与金句卡片"
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .groupedStudyCard(palette)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("阅读手账与笔记")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
    }
}
