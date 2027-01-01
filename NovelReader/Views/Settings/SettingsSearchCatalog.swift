import SwiftUI

enum SettingsSearchTarget: Hashable, Sendable {
    case route(SettingsView.SettingsDetailRoute)
    case typographySheet
}

struct SettingsSearchItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let section: String
    let systemImage: String
    let keywords: [String]
    let target: SettingsSearchTarget
}

enum SettingsSearchCatalog {
    static let allItems: [SettingsSearchItem] = [
        SettingsSearchItem(
            id: "themeStudio",
            title: "外观、主题与壁纸工坊",
            subtitle: "主题切换、在线主题广场、双模壁纸、28 图标槽位、动效与白噪音",
            section: "外观与主题",
            systemImage: "paintpalette.fill",
            keywords: ["主题", "壁纸", "图标", "液态玻璃", "深色", "浅色", "广场", "更新", "发布", "theme", "qtheme", "启动动画", "加载动画"],
            target: .route(.themeStudio)
        ),
        SettingsSearchItem(
            id: "tabBarVisibility",
            title: "底栏栏目显示与图标自定义",
            subtitle: "自由开关发现、伴读、手账栏目，书架、设置与搜索常驻",
            section: "外观与主题",
            systemImage: "dock.rectangle",
            keywords: ["底栏", "导航栏", "栏目", "tab", "dock", "隐藏", "发现", "伴读", "手账", "图标"],
            target: .route(.readingLayoutHub)
        ),
        SettingsSearchItem(
            id: "typography",
            title: "默认字体、字号与中文精排",
            subtitle: "字号、行距、段距、盘古之白、标点挤压、繁简转换、竖排古籍",
            section: "阅读体验",
            systemImage: "textformat.size",
            keywords: ["字体", "字号", "行距", "段距", "排版", "精排", "盘古", "标点", "挤压", "中西文", "竖排", "繁简", "font", "typography"],
            target: .typographySheet
        ),
        SettingsSearchItem(
            id: "bookSources",
            title: "书源管理与远程订阅",
            subtitle: "导入 Legado 书源 JSON、订阅链接自动更新、书源体检与规则调试",
            section: "内容与书源",
            systemImage: "tray.2.fill",
            keywords: ["书源", "订阅", "legado", "json", "体检", "失效", "规则", "导入", "换源", "source"],
            target: .route(.bookSources)
        ),
        SettingsSearchItem(
            id: "customAPI",
            title: "自定义 API 书城接口",
            subtitle: "接入私有阅读 API 与接口鉴权配置",
            section: "内容与书源",
            systemImage: "network",
            keywords: ["api", "接口", "私有", "服务器"],
            target: .route(.customAPI)
        ),
        SettingsSearchItem(
            id: "opds",
            title: "私有书库 OPDS",
            subtitle: "连接 Calibre-Web、Komga、Kavita 远程书库",
            section: "内容与书源",
            systemImage: "books.vertical.fill",
            keywords: ["opds", "calibre", "komga", "kavita", "nas", "私有书库"],
            target: .route(.opds)
        ),
        SettingsSearchItem(
            id: "ttsEngine",
            title: "TTS 听书语音与多角色剧场",
            subtitle: "系统语音、Edge、OpenAI、自定义 HTTP 音源、发音词典与离线合成",
            section: "阅读与听书",
            systemImage: "waveform",
            keywords: ["tts", "听书", "语音", "朗读", "音色", "发音", "词典", "edge", "openai", "http", "多角色", "mimo", "轻悦", "白噪音"],
            target: .route(.ttsEngine)
        ),
        SettingsSearchItem(
            id: "aiCompanion",
            title: "AI 伴读模型与伴读设置",
            subtitle: "AI 服务商配置、人物志、剧情脑图、伴读精灵与用量统计",
            section: "阅读与听书",
            systemImage: "sparkles",
            keywords: ["ai", "伴读", "模型", "人物", "伏笔", "脑图", "剧情", "精灵", "apikey", "llm", "gemini", "deepseek"],
            target: .route(.aiCompanion)
        ),
        SettingsSearchItem(
            id: "eyeCare",
            title: "护眼滤镜与墨水屏模式",
            subtitle: "色温调节、柔光护眼、E-Ink 高对比度仿真",
            section: "阅读与听书",
            systemImage: "eye.fill",
            keywords: ["护眼", "色温", "墨水屏", "eink", "蓝光", "夜间"],
            target: .route(.eyeCare)
        ),
        SettingsSearchItem(
            id: "sceneAutomation",
            title: "题材与时段自动换肤",
            subtitle: "按昼夜时段或书籍题材自动切换主题与书架布局",
            section: "阅读与听书",
            systemImage: "clock.badge.checkmark",
            keywords: ["自动换肤", "定时", "日夜", "题材", "场景", "自动化"],
            target: .route(.sceneAutomation)
        ),
        SettingsSearchItem(
            id: "ipadLayout",
            title: "iPad 宽屏与双栏布局",
            subtitle: "横屏双栏排版、分栏侧边伴读与宽屏适配",
            section: "阅读与听书",
            systemImage: "ipad.landscape",
            keywords: ["ipad", "双栏", "分屏", "横屏", "宽屏"],
            target: .route(.ipadLayout)
        ),
        SettingsSearchItem(
            id: "notesLibrary",
            title: "书房摘录、划线与有声摘录",
            subtitle: "管理全库划线批注、回放有声摘录、导出 Obsidian / Markdown / 长图",
            section: "手帐与规则",
            systemImage: "highlighter",
            keywords: ["笔记", "摘录", "划线", "有声摘录", "obsidian", "markdown", "金句", "手帐"],
            target: .route(.notesLibrary)
        ),
        SettingsSearchItem(
            id: "readingStats",
            title: "阅读手帐与时长统计",
            subtitle: "阅读热力图、连续打卡、月报与年度总结",
            section: "手帐与规则",
            systemImage: "chart.bar.fill",
            keywords: ["统计", "手帐", "热力图", "月报", "年报", "时长", "打卡"],
            target: .route(.readingStats)
        ),
        SettingsSearchItem(
            id: "replaceRules",
            title: "正文净化与替换规则",
            subtitle: "正则表达式去广告、水印、错别字替换与导出",
            section: "手帐与规则",
            systemImage: "wand.and.rays",
            keywords: ["净化", "替换", "广告", "水印", "正则", "regex", "replace"],
            target: .route(.replaceRules)
        ),
        SettingsSearchItem(
            id: "highlightRules",
            title: "正文关键词高亮规则",
            subtitle: "自动高亮设定词、关键词与自定义标注颜色",
            section: "手帐与规则",
            systemImage: "text.badge.star",
            keywords: ["高亮", "关键词", "颜色", "highlight"],
            target: .route(.highlightRules)
        ),
        SettingsSearchItem(
            id: "contextualTypesetting",
            title: "语境排版与对话气泡",
            subtitle: "对白气泡、书信/公告卡片、情绪微排版效果",
            section: "手帐与规则",
            systemImage: "text.bubble.fill",
            keywords: ["语境", "对话", "气泡", "沉浸", "排版"],
            target: .route(.contextualTypesetting)
        ),
        SettingsSearchItem(
            id: "smartFormat",
            title: "网文智能整理",
            subtitle: "自动过滤作者废话 PS、站点水印、智能分段与标点规整",
            section: "手帐与规则",
            systemImage: "sparkles.rectangle.stack",
            keywords: ["智能整理", "作者的话", "ps", "分段", "清洗", "标点"],
            target: .route(.smartFormat)
        ),
        SettingsSearchItem(
            id: "cloudSpace",
            title: "观页云空间（跨端同步与网页工作台）",
            subtitle: "邮箱验证码一键同步书架进度与笔记，支持电脑端浏览器查阅与 Markdown 导出",
            section: "同步与存储",
            systemImage: "cloud.fill",
            keywords: ["云空间", "云同步", "跨端", "网页", "工作台", "cloudflare", "同步", "备份", "markdown"],
            target: .route(.cloudSpace)
        ),
        SettingsSearchItem(
            id: "timeMachine",
            title: "本地备份与时光机",
            subtitle: "全量分模块备份、AES-GCM 加密、授权目录自动定时备份与本地导入恢复",
            section: "同步与存储",
            systemImage: "externaldrive.fill.badge.checkmark",
            keywords: ["本地备份", "备份", "恢复", "时光机", "加密", "快照", "导出", "文件", "目录", "自动备份", "guanyebackup", "backup"],
            target: .route(.timeMachine)
        ),
        SettingsSearchItem(
            id: "webDAV",
            title: "WebDAV 云备份同步",
            subtitle: "坚果云 / 群晖 / Alist 云端增量备份与本地书原文件同步",
            section: "同步与存储",
            systemImage: "icloud.and.arrow.up",
            keywords: ["webdav", "坚果云", "群晖", "nas", "alist", "云备份", "同步"],
            target: .route(.webDAV)
        ),
        SettingsSearchItem(
            id: "iCloudSync",
            title: "iCloud 跨设备同步",
            subtitle: "Apple 设备间通过 CloudKit 私有库同步书架与进度",
            section: "同步与存储",
            systemImage: "icloud.fill",
            keywords: ["icloud", "cloudkit", "同步", "多设备", "苹果"],
            target: .route(.iCloudSync)
        ),
        SettingsSearchItem(
            id: "wifiTransfer",
            title: "局域网 Wi-Fi 传书",
            subtitle: "电脑浏览器局域网直传 TXT / EPUB / MOBI / AZW3 / 主题与书源",
            section: "同步与存储",
            systemImage: "wifi",
            keywords: ["wifi", "传书", "局域网", "电脑", "mobi", "azw3", "epub", "txt"],
            target: .route(.wifiTransfer)
        ),
        SettingsSearchItem(
            id: "offlineDownloads",
            title: "离线下载中心",
            subtitle: "管理在读小说与漫画的批量离线缓存队列",
            section: "同步与存储",
            systemImage: "arrow.down.circle.fill",
            keywords: ["离线", "下载", "缓存", "队列", "预加载"],
            target: .route(.offlineDownloads)
        ),
        SettingsSearchItem(
            id: "cacheStorage",
            title: "缓存与存储空间管理",
            subtitle: "查看本地书库、封面、离线音频占用并按需清理",
            section: "同步与存储",
            systemImage: "internaldrive.fill",
            keywords: ["缓存", "清理", "存储", "空间", "体积", "cache"],
            target: .route(.cacheStorage)
        ),
        SettingsSearchItem(
            id: "diagnosticLogs",
            title: "诊断日志与异常排查",
            subtitle: "查看崩溃记录、书源与导入日志并导出诊断报告",
            section: "诊断与安全",
            systemImage: "doc.text.magnifyingglass",
            keywords: ["日志", "诊断", "崩溃", "报错", "调试", "log", "crash"],
            target: .route(.diagnosticLogs)
        )
    ]

    static func search(_ rawQuery: String) -> [SettingsSearchItem] {
        let tokens = rawQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !tokens.isEmpty else { return [] }

        let scored: [(item: SettingsSearchItem, score: Int)] = allItems.compactMap { item in
            let titleLower = item.title.lowercased()
            let subLower = item.subtitle.lowercased()
            let secLower = item.section.lowercased()
            let keysLower = item.keywords.map { $0.lowercased() }

            var totalScore = 0
            for token in tokens {
                if titleLower.contains(token) {
                    totalScore += 10
                } else if keysLower.contains(where: { $0.contains(token) }) {
                    totalScore += 6
                } else if subLower.contains(token) {
                    totalScore += 4
                } else if secLower.contains(token) {
                    totalScore += 2
                } else {
                    return nil
                }
            }
            return (item, totalScore)
        }
        return scored.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.item.title < rhs.item.title
        }.map(\.item)
    }
}

struct SettingsInlineSearchBar: View {
    @Binding var query: String
    let palette: AppSkinPalette

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkMuted)

            TextField("搜索设置项（如 备份、精排、TTS、书源、加密…）", text: $query)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索关键词")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 42)
        .groupedStudyCard(palette)
    }
}

struct SettingsSearchResultsList<RouteLinkContent: View>: View {
    let query: String
    let palette: AppSkinPalette
    let onOpenTypographySheet: () -> Void
    let routeLink: (SettingsView.SettingsDetailRoute, SettingsSearchItem) -> RouteLinkContent

    var body: some View {
        let hits = SettingsSearchCatalog.search(query)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("搜索结果（\(hits.count)）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
            }
            .padding(.horizontal, 4)

            if hits.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.title3)
                        .foregroundStyle(palette.inkMuted)
                    Text("未找到与「\(query)」相关的设置项")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    Text("试试搜索：备份、字体、精排、书源、TTS、AI、护眼、主题")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .groupedStudyCard(palette)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(hits.enumerated()), id: \.element.id) { idx, item in
                        switch item.target {
                        case .route(let route):
                            routeLink(route, item)
                        case .typographySheet:
                            Button(action: onOpenTypographySheet) {
                                SettingsSearchHitRow(item: item, palette: palette)
                            }
                            .buttonStyle(.plain)
                        }
                        if idx < hits.count - 1 {
                            Divider().opacity(0.26).padding(.leading, 48)
                        }
                    }
                }
                .groupedStudyCard(palette)
            }
        }
    }
}

struct SettingsSearchHitRow: View {
    let item: SettingsSearchItem
    let palette: AppSkinPalette

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 30, height: 30)
                .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.settingsTitleColor)
                        .lineLimit(1)
                    Text(item.section)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(palette.cardElevated, in: Capsule())
                }
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(palette.settingsSubtitleColor)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkMuted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}
