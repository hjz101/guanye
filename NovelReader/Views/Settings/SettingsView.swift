import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager
    @Environment(TTSPlayer.self) private var ttsPlayer
    @Query private var bookSources: [BookSourceRecord]
    @Query private var replaceRules: [ReplaceRule]
    @Query private var readingSessions: [ReadingSession]

    @State private var showTypographySheet = false
    @State private var coverCacheBytes: Int64 = 0
    @State private var detailedLoggingEnabled = AppDiagnosticLog.shared.isDetailedLoggingEnabled
    @State private var aiCompanion = AIReadingCompanionStore.shared
    @State private var highlightRuleStore = HighlightRuleStore.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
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

    private var enabledSourcesCount: Int {
        bookSources.filter(\.enabled).count
    }

    private var enabledRulesCount: Int {
        replaceRules.filter(\.isEnabled).count
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        StudyPageHeader(
                            subtitle: "观页 · 书房偏好与内容源",
                            title: "设置",
                            palette: palette
                        )

                        // 1. Two-Column Hero Study Dashboard Cards
                        HStack(spacing: 12) {
                            NavigationLink {
                                ReadingStatsView()
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text("今日阅读")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(palette.inkMuted)
                                        Spacer()
                                        HStack(spacing: 2) {
                                            Text("手账")
                                                .font(.caption.weight(.medium))
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 9, weight: .semibold))
                                        }
                                        .foregroundStyle(palette.accent)
                                    }

                                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                                        Text("\(todayMinutes)")
                                            .font(.system(size: 26, weight: .bold).monospacedDigit())
                                            .foregroundStyle(palette.inkPrimary)
                                        Text("分钟")
                                            .font(.caption)
                                            .foregroundStyle(palette.inkSecondary)
                                    }

                                    Text(streakDays > 0 ? "连续打卡 \(streakDays) 天" : "开启今日阅读记录")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(palette.inkMuted)
                                        .lineLimit(1)
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .studyCard(palette, cornerRadius: 18)
                            }
                            .buttonStyle(.plain)

                            Button {
                                showTypographySheet = true
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text("默认排版")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(palette.inkMuted)
                                        Spacer()
                                        HStack(spacing: 2) {
                                            Text("定制")
                                                .font(.caption.weight(.medium))
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 9, weight: .semibold))
                                        }
                                        .foregroundStyle(palette.accent)
                                    }

                                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                                        Text(settings.activeFontDisplayName)
                                            .font(Font(settings.typographyConfig.resolvedUIFont(size: 20, weight: .semibold)))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                        Text("· \(Int(settings.fontSize))")
                                            .font(.subheadline.monospacedDigit().weight(.medium))
                                            .foregroundStyle(palette.inkSecondary)
                                    }
                                    .frame(height: 31, alignment: .bottomLeading)

                                    Text("\(settings.theme.displayName)主题 · \(settings.pageTurnMode.displayName)翻页")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                        .lineLimit(1)
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .studyCard(palette, cornerRadius: 18)
                            }
                            .buttonStyle(.plain)
                        }

                        // 2. Standalone Full-Width 3-Card Skin Strip + Theme Studio Entry
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline) {
                                Text("界面皮肤")
                                    .font(.bookSerif(size: 16, weight: .semibold))
                                    .foregroundStyle(palette.inkSecondary)
                                Spacer()
                                NavigationLink {
                                    ThemeStudioView()
                                } label: {
                                    HStack(spacing: 3) {
                                        Text("主题工坊")
                                            .font(.caption.weight(.semibold))
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .semibold))
                                    }
                                    .foregroundStyle(palette.accent)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 4)

                            HStack(spacing: 10) {
                                ForEach(AppSkinKind.allCases) { skin in
                                    let preview = AppSkinPalette.palette(for: skin, colorScheme: colorScheme)
                                    let skinPackID = ThemePack.builtInID(for: skin)
                                    let isSelected = (themeManager.effectivePack(for: colorScheme).id == skinPackID)
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.22)) {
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
                                            // 3-segment color preview bar
                                            HStack(spacing: 0) {
                                                preview.accent
                                                preview.cardElevated
                                                preview.canvasTop
                                            }
                                            .frame(height: 8)
                                            .clipShape(Capsule())
                                            .overlay(
                                                Capsule().strokeBorder(preview.cardBorder, lineWidth: 0.5)
                                            )

                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 4) {
                                                    Text(skin.displayName)
                                                        .font(.bookSerif(size: 13.5, weight: .bold))
                                                        .foregroundStyle(preview.inkPrimary)
                                                        .lineLimit(1)
                                                    Spacer(minLength: 0)
                                                    if isSelected {
                                                        Image(systemName: "checkmark")
                                                            .font(.system(size: 10.5, weight: .bold))
                                                            .foregroundStyle(preview.accent)
                                                    }
                                                }
                                                Text(skin.tagline)
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(preview.inkMuted)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .padding(11)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background {
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .fill(preview.cardSurface)
                                                .shadow(
                                                    color: preview.usesHardShadow ? preview.shelfShadow : .clear,
                                                    radius: 0,
                                                    x: preview.usesHardShadow ? 2 : 0,
                                                    y: preview.usesHardShadow ? 2 : 0
                                                )
                                        }
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .strokeBorder(
                                                    isSelected ? preview.accent : preview.cardBorder,
                                                    lineWidth: isSelected ? 2 : preview.cardBorderWidth
                                                )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            let currentEffectivePack = themeManager.effectivePack(for: colorScheme)
                            let isCoreSkinPack = AppSkinKind.allCases.contains { ThemePack.builtInID(for: $0) == currentEffectivePack.id }
                            if !isCoreSkinPack || themeManager.autoSwitchDayNightPacks || themeManager.appearanceMode != .system {
                                NavigationLink {
                                    ThemeStudioView()
                                } label: {
                                    HStack(spacing: 8) {
                                        StudyBadge(
                                            text: themeManager.autoSwitchDayNightPacks
                                                ? "日夜联动"
                                                : (currentEffectivePack.isBuiltIn ? "典藏主题" : "自定义主题"),
                                            palette: palette
                                        )
                                        Text(currentEffectivePack.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                            .lineLimit(1)
                                        if themeManager.appearanceMode != .system {
                                            Text("· \(themeManager.appearanceMode.shortName)")
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkMuted)
                                        }
                                        Spacer()
                                        Text("管理 ›")
                                            .font(.caption)
                                            .foregroundStyle(palette.accent)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .studyCard(palette, cornerRadius: 14)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        // 3. Content Sources & Purification
                        settingsGroup(title: "内容源与净化") {
                            NavigationLink {
                                BookSourceManagerView()
                            } label: {
                                settingsRow(
                                    slot: .settingsSources,
                                    title: "开源书源 3.0",
                                    subtitle: "支持 jsLib、loginUi 与单源调试器",
                                    badge: "\(enabledSourcesCount) 启用",
                                    accentBadge: enabledSourcesCount > 0
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                CustomAPISettingsView()
                            } label: {
                                settingsRow(
                                    slot: .settingsAPI,
                                    title: "自有后端 API",
                                    subtitle: apiConfig.useMockMode ? "内置示例书库已开启" : (apiConfig.baseURL.isEmpty ? "尚未填写接口地址" : apiConfig.baseURL),
                                    badge: apiConfig.useMockMode ? "Mock" : (apiConfig.baseURL.isEmpty ? "未配置" : "已连接"),
                                    accentBadge: false
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                OPDSCatalogListView()
                            } label: {
                                settingsRow(
                                    slot: .settingsSources,
                                    title: "私有书库 OPDS",
                                    subtitle: "Calibre-Web / Komga / Kavita 直连",
                                    badge: "HTTPS",
                                    accentBadge: false
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                ReplaceRulesView()
                            } label: {
                                settingsRow(
                                    slot: .settingsReplace,
                                    title: "正文净化规则",
                                    subtitle: "正则过滤广告与错乱水印",
                                    badge: "\(enabledRulesCount) 启用",
                                    accentBadge: false
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                HighlightRulesView()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "highlighter")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(width: 34, height: 34)
                                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("正文高亮规则")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                        Text("关键词、人名、对话与正则自动高亮")
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 8)

                                    Text("\(highlightRuleStore.enabledCount) 启用")
                                        .font(.caption2.monospacedDigit().weight(.medium))
                                        .foregroundStyle(highlightRuleStore.enabledCount > 0 ? palette.accent : palette.inkSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(
                                            highlightRuleStore.enabledCount > 0 ? palette.accent.opacity(0.12) : palette.cardElevated,
                                            in: Capsule()
                                        )

                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkMuted)
                                }
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                TTSEngineConfigView()
                            } label: {
                                settingsRow(
                                    slot: .readerTTS,
                                    title: "听书引擎与 AI 语音",
                                    subtitle: ttsPlayer.engineConfig.activeEngine.tagline,
                                    badge: ttsPlayer.selectedVoiceDisplayName,
                                    accentBadge: ttsPlayer.engineConfig.activeEngine != .system
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                AICompanionSettingsView()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(width: 34, height: 34)
                                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("AI 伴读助手")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                        Text(aiCompanion.isConfigured ? "防剧透前情提要、人物速查与本章精要" : "配置 OpenAI 兼容接口开启阅读伴读")
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 8)

                                    let modelBadge = aiCompanion.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
                                    Text(aiCompanion.isConfigured ? "\(aiCompanion.apiProtocol.shortBadge) · \(modelBadge.isEmpty ? "已配置" : modelBadge)" : "未配置")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(aiCompanion.isConfigured ? palette.accent : palette.inkSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(
                                            aiCompanion.isConfigured ? palette.accent.opacity(0.12) : palette.cardElevated,
                                            in: Capsule()
                                        )
                                        .lineLimit(1)

                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkMuted)
                                }
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                        }

                        // 4. Transfer & Cloud Sync
                        settingsGroup(title: "书房笔记与云同步") {
                            NavigationLink {
                                ReadingNotesLibraryView()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "highlighter")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(width: 34, height: 34)
                                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("书房摘录与划线本")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(palette.inkPrimary)
                                        Text("汇总全部高亮划线、批注与金句书签卡片")
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkMuted)
                                }
                                .padding(.vertical, 8)
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                OfflineDownloadCenterView()
                            } label: {
                                settingsRow(
                                    slot: .settingsWiFi,
                                    title: "缓存与下载中心",
                                    subtitle: "章节 / 漫画 / 有声书统一排队",
                                    badge: "离线",
                                    accentBadge: false
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                WiFiTransferView()
                            } label: {
                                settingsRow(
                                    slot: .settingsWiFi,
                                    title: "局域网 Wi-Fi 传书",
                                    subtitle: "拖拽导入书籍、书源、字体与主题包",
                                    badge: "开启",
                                    accentBadge: true
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                WebDAVSettingsView()
                            } label: {
                                settingsRow(
                                    slot: .settingsWebDAV,
                                    title: "WebDAV 云备份",
                                    subtitle: "坚果云 / NAS 进度与书源同步",
                                    badge: "配置",
                                    accentBadge: false
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        // 5. Storage & Privacy
                        settingsGroup(title: "空间与隐私") {
                            NavigationLink {
                                CacheStorageView()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "internaldrive")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(width: 34, height: 34)
                                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("缓存与存储空间")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                        Text("查看并清理封面图片与离线章节缓存")
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 8)

                                    Text(ByteCountFormatter.string(fromByteCount: coverCacheBytes, countStyle: .file))
                                        .font(.caption2.monospacedDigit().weight(.medium))
                                        .foregroundStyle(palette.inkSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(palette.cardElevated, in: Capsule())

                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkMuted)
                                }
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                DiagnosticLogsView()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "stethoscope")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(width: 34, height: 34)
                                        .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("诊断与运行日志")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(palette.inkPrimary)
                                        Text("查看、导出日志，或开关持续保存详细日志")
                                            .font(.caption2)
                                            .foregroundStyle(palette.inkMuted)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 8)

                                    Text(detailedLoggingEnabled ? "详细" : "标准")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(detailedLoggingEnabled ? palette.accent : palette.inkSecondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(
                                            detailedLoggingEnabled ? palette.accent.opacity(0.12) : palette.cardElevated,
                                            in: Capsule()
                                        )

                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkMuted)
                                }
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            HStack(spacing: 12) {
                                ThemeSlotIconView(slot: .settingsPrivacy, size: 15, weight: .semibold)
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 34, height: 34)
                                    .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("书房隐私锁")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text("返回前台时使用 Face ID / 密码解锁")
                                        .font(.caption2)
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
                            .padding(.vertical, 10)
                        }

                        // 6. Refined Book Colophon Footer
                        VStack(spacing: 4) {
                            HStack(spacing: 4) {
                                Text("观页")
                                    .font(.bookSerif(size: 13, weight: .semibold))
                                    .foregroundStyle(palette.inkSecondary)
                                Text("· v0.2.0")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                            }
                            Text("本地 TXT / EPUB · 阅读 3.0 引擎")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 6)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                coverCacheBytes = CoverImageCache.shared.diskCacheSizeBytes() + AudioEpisodeCache.shared.diskCacheSizeBytes()
                detailedLoggingEnabled = AppDiagnosticLog.shared.isDetailedLoggingEnabled
            }
            .sheet(isPresented: $showTypographySheet) {
                ReaderSettingsSheet(showHeaderPreview: true) {}
                    .presentationDetents([.height(486), .large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
            }
        }
    }

    private func settingsGroup<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.bookSerif(size: 16, weight: .semibold))
                .foregroundStyle(palette.inkSecondary)
                .padding(.leading, 4)

            VStack(spacing: 0) {
                content()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .studyCard(palette, cornerRadius: 18)
        }
    }

    private func settingsRow(
        slot: ThemeIconSlot,
        title: String,
        subtitle: String,
        badge: String,
        accentBadge: Bool
    ) -> some View {
        HStack(spacing: 12) {
            ThemeSlotIconView(slot: slot, size: 15, weight: .semibold)
                .foregroundStyle(palette.accent)
                .frame(width: 34, height: 34)
                .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(badge)
                .font(.caption2.monospacedDigit().weight(accentBadge ? .semibold : .medium))
                .foregroundStyle(accentBadge ? palette.accent : palette.inkSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    accentBadge ? palette.accent.opacity(0.12) : palette.cardElevated,
                    in: Capsule()
                )

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
        }
        .padding(.vertical, 10)
    }
}
