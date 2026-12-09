import SwiftData
import SwiftUI

/// De-bloated root Settings hub: 1 concise Reading Journal summary card + 4 logical Level-2 hubs
/// so related settings live together cleanly instead of 17 flat rows on one page.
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

    private var enabledTextRulesCount: Int {
        replaceRules.filter(\.isEnabled).count + highlightRuleStore.enabledCount
    }

    private var assetLibraryCount: Int {
        _ = themeManager.assetLibraryRevision
        return themeManager.assetStore.libraryAssets(kind: nil, includeBuiltInSVG: true).count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("设置")
                        .font(.appTitle(size: 32, weight: .bold, palette: palette))
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 2)
                        .padding(.top, 4)

                    // 1. Compact Reading Journal Entry (Stats + Goals + Notes consolidated)
                    NavigationLink {
                        SettingsJournalHubView()
                    } label: {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("阅读手账 · 统计 / 目标 / 笔记")
                                    .font(.caption)
                                    .foregroundStyle(palette.inkMuted)
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text("今日 \(todayMinutes) 分钟")
                                        .font(.title3.weight(.bold).monospacedDigit())
                                        .foregroundStyle(palette.inkPrimary)
                                    if streakDays > 0 {
                                        Text("· 连续 \(streakDays) 天")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(palette.inkSecondary)
                                    }
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkMuted)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 15)
                        .groupedStudyCard(palette)
                    }
                    .buttonStyle(.plain)

                    // 2. Four Logical Level-2 Hubs
                    VStack(spacing: 0) {
                        NavigationLink {
                            ThemeStudioView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .settingsTheme,
                                title: "外观与自定义主题",
                                subtitle: "主题画廊 · 点选实时编辑 · 底栏模式",
                                badge: themeManager.effectivePack(for: colorScheme).name,
                                accentBadge: true
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.3).padding(.leading, 47)

                        NavigationLink {
                            ThemeAssetLibraryView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                systemImage: "square.stack.3d.up",
                                title: "主题素材库",
                                subtitle: "壁纸 · 自定义图标 · SVG 装饰",
                                badge: "\(assetLibraryCount) 项"
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.3).padding(.leading, 47)

                        NavigationLink {
                            SettingsReadingHubView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .readerTypography,
                                title: "阅读、听书与 AI 伴读",
                                subtitle: "默认排版 · 页眉页脚 · TTS 语音 · AI 接口",
                                badge: "\(settings.activeFontDisplayName) \(Int(settings.fontSize))"
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .groupedStudyCard(palette)

                    // 2B. Standalone Book Sources & Library Interfaces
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
                                    badge: "\(enabledSourcesCount) 启用",
                                    accentBadge: enabledSourcesCount > 0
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

                    // 2C. Text Rules & Data Maintenance
                    VStack(spacing: 0) {
                        NavigationLink {
                            SettingsTextRulesHubView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .settingsReplace,
                                title: "正文净化与高亮规则",
                                subtitle: "正则过滤广告水印 · 关键词与对话自动高亮",
                                badge: "\(enabledTextRulesCount) 条",
                                accentBadge: enabledTextRulesCount > 0
                            )
                        }
                        .buttonStyle(.plain)

                        Divider().opacity(0.3).padding(.leading, 47)

                        NavigationLink {
                            SettingsDataHubView()
                        } label: {
                            SettingsHubRow(
                                palette: palette,
                                slot: .settingsWebDAV,
                                title: "同步、缓存与诊断",
                                subtitle: "WebDAV · Wi-Fi 传书 · 隐私锁 · 诊断日志",
                                badge: ByteCountFormatter.string(fromByteCount: coverCacheBytes, countStyle: .file)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .groupedStudyCard(palette)

                    // 3. Minimal Colophon
                    HStack(spacing: 4) {
                        Text("观页")
                            .font(.appTitle(size: 12.5, weight: .semibold, palette: palette))
                            .foregroundStyle(palette.inkSecondary)
                        Text("· v0.2.0")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .trackDockScrollCollapse()
            .groupedStudyCanvas(palette)
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                coverCacheBytes = CoverImageCache.shared.diskCacheSizeBytes() + AudioEpisodeCache.shared.diskCacheSizeBytes()
            }
        }
    }
}
