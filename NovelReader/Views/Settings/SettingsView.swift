import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Query private var bookSources: [BookSourceRecord]
    @Query private var replaceRules: [ReplaceRule]

    @State private var showTypographySheet = false

    private var palette: AppSkinPalette {
        AppSkinPalette.palette(for: settings.appSkin, colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                palette.canvasGradient.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("轻阅 · 书房偏好与内容源")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                            Text("设置")
                                .font(.bookSerif(size: 32, weight: .bold))
                                .foregroundStyle(palette.inkPrimary)
                        }

                        // Appearance & Reading Customization Card
                        settingsGroup(title: "阅读外观与排版") {
                            Button {
                                showTypographySheet = true
                            } label: {
                                settingsRow(
                                    icon: "textformat.size",
                                    title: "字体、排版与自定义配色",
                                    subtitle: "\(settings.activeFontDisplayName) · \(Int(settings.fontSize))pt · \(settings.theme.displayName)",
                                    trailing: "定制"
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("界面皮肤")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Spacer()
                                    Text(settings.appSkin.displayName)
                                        .font(.caption)
                                        .foregroundStyle(palette.accent)
                                }

                                HStack(spacing: 10) {
                                    ForEach(AppSkinKind.allCases) { skin in
                                        let preview = AppSkinPalette.palette(for: skin, colorScheme: colorScheme)
                                        let isSelected = settings.appSkin == skin
                                        Button {
                                            withAnimation(.easeInOut(duration: 0.22)) {
                                                settings.appSkin = skin
                                            }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 6) {
                                                HStack(spacing: 5) {
                                                    Circle().fill(preview.canvasTop).frame(width: 14, height: 14)
                                                        .overlay(Circle().strokeBorder(preview.inkPrimary.opacity(0.25), lineWidth: 0.6))
                                                    Circle().fill(preview.accent).frame(width: 14, height: 14)
                                                    Spacer()
                                                    if isSelected {
                                                        Image(systemName: "checkmark.circle.fill")
                                                            .font(.caption)
                                                            .foregroundStyle(preview.accent)
                                                    }
                                                }
                                                Text(skin.displayName)
                                                    .font(.bookSerif(size: 13.5, weight: .semibold))
                                                    .foregroundStyle(preview.inkPrimary)
                                                Text(skin.tagline)
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(preview.inkMuted)
                                                    .lineLimit(1)
                                            }
                                            .padding(10)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(preview.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .strokeBorder(isSelected ? preview.accent : preview.cardBorder, lineWidth: isSelected ? 1.8 : 0.8)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.vertical, 10)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                ReadingStatsView()
                            } label: {
                                settingsRow(
                                    icon: "chart.bar.doc.horizontal",
                                    title: "阅读手账与统计",
                                    subtitle: "今日时长、连续打卡天数与近七日阅读分布",
                                    trailing: "查看"
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            HStack(spacing: 12) {
                                Image(systemName: "faceid")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(width: 32, height: 32)
                                    .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("书房隐私锁（Face ID / 密码）")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Text("启动或返回前台时验证身份解锁")
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkMuted)
                                }

                                Spacer()

                                Toggle("", isOn: Binding(
                                    get: { settings.appLockEnabled },
                                    set: { settings.appLockEnabled = $0 }
                                ))
                                .labelsHidden()
                            }
                            .padding(.vertical, 10)
                        }

                        // Online Sources Card
                        settingsGroup(title: "在线内容源") {
                            NavigationLink {
                                CustomAPISettingsView()
                            } label: {
                                settingsRow(
                                    icon: "server.rack",
                                    title: "自有后端 API",
                                    subtitle: apiConfig.useMockMode ? "内置 Mock 示例书库已开启" : (apiConfig.baseURL.isEmpty ? "尚未填写接口地址" : apiConfig.baseURL),
                                    trailing: apiConfig.useMockMode ? "Mock" : (apiConfig.baseURL.isEmpty ? "未配置" : "已连接")
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                BookSourceManagerView()
                            } label: {
                                settingsRow(
                                    icon: "doc.text.magnifyingglass",
                                    title: "开源书源 3.0（Legado）",
                                    subtitle: "支持 jsLib、loginUi 动态表单与单源调试器",
                                    trailing: "\(bookSources.filter(\.enabled).count) 启用"
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                ReplaceRulesView()
                            } label: {
                                settingsRow(
                                    icon: "wand.and.stars",
                                    title: "正文净化替换规则",
                                    subtitle: "正则去广告水印，兼容 Legado 净化规则导入",
                                    trailing: "\(replaceRules.filter(\.isEnabled).count) 启用"
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        // Sync & Tools Card
                        settingsGroup(title: "数据同步与传书") {
                            NavigationLink {
                                WiFiTransferView()
                            } label: {
                                settingsRow(
                                    icon: "wifi",
                                    title: "局域网 Wi-Fi 传书",
                                    subtitle: "电脑浏览器拖拽导入 TXT / EPUB / 书源 / 字体",
                                    trailing: "开启"
                                )
                            }
                            .buttonStyle(.plain)

                            Divider().opacity(0.35).padding(.leading, 44)

                            NavigationLink {
                                WebDAVSettingsView()
                            } label: {
                                settingsRow(
                                    icon: "externaldrive.badge.icloud",
                                    title: "WebDAV 备份与恢复",
                                    subtitle: "兼容坚果云 / NAS，同步进度、书签、书源与规则",
                                    trailing: "配置"
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        // Local Format & About
                        settingsGroup(title: "关于轻阅") {
                            settingsRow(
                                icon: "doc.plaintext",
                                title: "本地阅读支持",
                                subtitle: "TXT（UTF-8 / GB18030 自动分章）与 EPUB",
                                trailing: "已启用",
                                showChevron: false
                            )
                            Divider().opacity(0.35).padding(.leading, 44)
                            settingsRow(
                                icon: "info.circle",
                                title: "版本",
                                subtitle: "NovelReader · iOS 26 原生引擎",
                                trailing: "0.2.0",
                                showChevron: false
                            )
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showTypographySheet) {
                ReaderSettingsSheet {}
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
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
            .padding(.vertical, 6)
            .studyCard(palette, cornerRadius: 20)
        }
    }

    private func settingsRow(
        icon: String,
        title: String,
        subtitle: String,
        trailing: String,
        showChevron: Bool = true
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 32, height: 32)
                .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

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

            Text(trailing)
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)

            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .padding(.vertical, 10)
    }
}

struct CustomAPISettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig

    @State private var testStatus: String?
    @State private var isTesting = false

    private var palette: AppSkinPalette {
        AppSkinPalette.palette(for: settings.appSkin, colorScheme: colorScheme)
    }

    var body: some View {
        @Bindable var apiConfig = apiConfig

        Form {
            Section {
                Toggle("启用自有 API 搜索", isOn: $apiConfig.isEnabled)
                Toggle("使用内置 Mock 示例数据", isOn: $apiConfig.useMockMode)
            } footer: {
                Text("开启 Mock 模式后无需真实服务器即可在「发现」页完整体验搜索、详情、入架与在线阅读。")
            }

            if !apiConfig.useMockMode {
                Section("服务器配置") {
                    TextField("Base URL（如 https://api.example.com）", text: $apiConfig.baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("Bearer Token（可选，存于系统钥匙串）", text: $apiConfig.bearerToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }

            Section("连通性测试") {
                Button {
                    Task { await runTest() }
                } label: {
                    HStack {
                        Text("测试连接")
                        Spacer()
                        if isTesting { ProgressView() }
                    }
                }
                .disabled(isTesting)

                if let testStatus {
                    Text(testStatus)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("标准 REST 接口约定") {
                Text("""
                GET /api/v1/books/search?q={keyword}
                GET /api/v1/books/{id}/chapters
                GET /api/v1/chapters/{id}/content
                """)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("自有后端 API")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func runTest() async {
        isTesting = true
        defer { isTesting = false }
        let provider = CustomAPIProvider(config: apiConfig.snapshot)
        do {
            testStatus = try await provider.testConnection()
        } catch {
            testStatus = "失败：\(error.localizedDescription)"
        }
    }
}
