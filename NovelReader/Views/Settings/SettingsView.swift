import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Query private var bookSources: [BookSourceRecord]

    var body: some View {
        NavigationStack {
            List {
                Section("在线内容源") {
                    NavigationLink {
                        CustomAPISettingsView()
                    } label: {
                        LabeledContent("自有后端 API", value: apiConfig.useMockMode ? "Mock 示例" : (apiConfig.baseURL.isEmpty ? "未配置" : "已配置"))
                    }

                    NavigationLink {
                        BookSourceManagerView()
                    } label: {
                        LabeledContent("开源书源 3.0", value: "\(bookSources.filter(\.enabled).count) 个已启用")
                    }
                }

                Section("本地阅读") {
                    LabeledContent("支持格式", value: "TXT / EPUB")
                    LabeledContent("编码识别", value: "UTF-8 / GB18030 / UTF-16")
                    Text("在阅读页点击屏幕中央即可呼出菜单，随时调整字号、行距、字体、主题与翻页动画。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("关于") {
                    LabeledContent("应用名称", value: "轻阅 (NovelReader)")
                    LabeledContent("版本", value: "0.1.0")
                }
            }
            .navigationTitle("设置")
        }
    }
}

struct CustomAPISettingsView: View {
    @Environment(CustomAPIConfigStore.self) private var apiConfig

    @State private var testStatus: String?
    @State private var isTesting = false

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
