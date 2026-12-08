import SwiftUI

struct CustomAPISettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager

    @State private var testStatus: String?
    @State private var isTesting = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        @Bindable var apiConfig = apiConfig

        Form {
            Section {
                Toggle("启用自有 API 搜索", isOn: $apiConfig.isEnabled)
                Toggle("使用内置 Mock 示例数据", isOn: $apiConfig.useMockMode)
            } footer: {
                Text("开启 Mock 模式后无需真实服务器即可在「发现」页完整体验搜索、详情、入架与在线阅读。")
                    .foregroundStyle(palette.inkSecondary)
            }
            .listRowBackground(palette.cardSurface)

            if !apiConfig.useMockMode {
                Section("服务器配置") {
                    TextField("Base URL（如 https://api.example.com）", text: $apiConfig.baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    SecureField("Bearer Token（可选，存于系统钥匙串）", text: $apiConfig.bearerToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    CredentialStatusView(state: apiConfig.credentialState, palette: palette, retry: apiConfig.retryCredential)
                }
                .listRowBackground(palette.cardSurface)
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
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .listRowBackground(palette.cardSurface)

            Section("标准 REST 接口约定") {
                Text("""
                GET /api/v1/books/search?q={keyword}
                GET /api/v1/books/{id}/chapters
                GET /api/v1/chapters/{id}/content
                GET /api/v1/chapters/{id}/comments
                """)
                .font(.caption.monospaced())
                .foregroundStyle(palette.inkSecondary)
            }
            .listRowBackground(palette.cardSurface)
        }
        .foregroundStyle(palette.inkPrimary)
        .tint(palette.accent)
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("自有后端 API")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onSubmit { apiConfig.flushCredentials() }
        .onDisappear { apiConfig.flushCredentials() }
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
