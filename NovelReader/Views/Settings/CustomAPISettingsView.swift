import SwiftUI
import UIKit

struct CustomAPISettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Environment(ThemeManager.self) private var themeManager

    @State private var testStatus: String?
    @State private var testSucceeded: Bool?
    @State private var latencyMS: Int?
    @State private var isTesting = false
    @State private var revealToken = false
    @State private var copiedEndpoint: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var isURLValid: Bool {
        let trimmed = apiConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil else { return false }
        return true
    }

    private var protocolBadgeText: String {
        let trimmed = apiConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let proto = trimmed.hasPrefix("http://") ? "HTTP" : "HTTPS"
        if let latencyMS, testSucceeded == true {
            return "\(proto) · \(latencyMS)ms"
        }
        if isTesting {
            return "\(proto) · 检测中…"
        }
        if testSucceeded == false {
            return "\(proto) · 连接异常"
        }
        return apiConfig.isEnabled ? "\(proto) · 待检测" : "未启用"
    }

    private var statusDotColor: Color {
        if !apiConfig.isEnabled { return palette.inkMuted }
        if isTesting { return palette.accent }
        if let testSucceeded {
            return testSucceeded ? .green : .red
        }
        return isURLValid ? palette.accent : palette.inkMuted
    }

    var body: some View {
        @Bindable var apiConfig = apiConfig

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                topologyHeroCard(isEnabled: $apiConfig.isEnabled)
                baseURLCard(baseURL: $apiConfig.baseURL)
                tokenCard(token: $apiConfig.bearerToken)
                endpointHealthMatrixCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .foregroundStyle(palette.inkPrimary)
        .tint(palette.accent)
        .studyCanvas(palette)
        .navigationTitle("自有后端 API")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onSubmit { apiConfig.flushCredentials() }
        .onDisappear { apiConfig.flushCredentials() }
    }

    // MARK: - 1E Topology Hero Card

    private func topologyHeroCard(isEnabled: Binding<Bool>) -> some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用自有 API 搜索")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("在「发现」与「搜索」页检索自建书库")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer()
                Toggle("", isOn: isEnabled)
                    .labelsHidden()
                    .tint(palette.accent)
            }

            Divider().opacity(0.25)

            // Dual-node connection topology diagram
            VStack(spacing: 10) {
                Text(protocolBadgeText)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(statusDotColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(statusDotColor.opacity(0.12), in: Capsule())

                HStack(spacing: 0) {
                    topologyNode(icon: "book.pages.fill", title: "观页 App", active: true)

                    GeometryReader { geo in
                        let w = geo.size.width
                        let h = geo.size.height
                        ZStack {
                            Path { path in
                                path.move(to: CGPoint(x: 4, y: h * 0.56))
                                path.addCurve(
                                    to: CGPoint(x: max(w - 4, 8), y: h * 0.44),
                                    control1: CGPoint(x: w * 0.35, y: h * 0.85),
                                    control2: CGPoint(x: w * 0.65, y: h * 0.15)
                                )
                            }
                            .stroke(
                                LinearGradient(
                                    colors: [palette.accent, statusDotColor.opacity(0.85)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                style: StrokeStyle(
                                    lineWidth: 2.2,
                                    lineCap: .round,
                                    dash: apiConfig.isEnabled ? [] : [5, 5]
                                )
                            )

                            Circle()
                                .fill(statusDotColor)
                                .frame(width: 9, height: 9)
                                .shadow(color: statusDotColor.opacity(0.45), radius: 5)
                        }
                    }
                    .frame(height: 44)

                    topologyNode(
                        icon: "server.rack",
                        title: "自有书库",
                        active: apiConfig.isEnabled && isURLValid
                    )
                }
            }

            HStack(spacing: 10) {
                if let testStatus {
                    HStack(spacing: 5) {
                        Image(systemName: testSucceeded == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(testSucceeded == true ? .green : .red)
                        Text(testStatus)
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(2)
                    }
                } else {
                    Text(isURLValid ? "地址格式有效，点击右侧测试连通性" : "请先填写有效的 HTTP(S) 服务地址")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(2)
                }

                Spacer(minLength: 6)

                Button {
                    Task { await runTest() }
                } label: {
                    HStack(spacing: 5) {
                        if isTesting {
                            ProgressView()
                                .scaleEffect(0.72)
                                .tint(palette.primaryButtonFg)
                        } else {
                            Image(systemName: "bolt.horizontal.fill")
                                .font(.caption2.weight(.semibold))
                        }
                        Text(isTesting ? "检测中" : "测试连接")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(palette.primaryButtonBg, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isTesting)
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 20, showOrnament: false)
    }

    private func topologyNode(icon: String, title: String, active: Bool) -> some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(active ? palette.accent.opacity(0.12) : palette.cardElevated)
                    .frame(width: 50, height: 50)
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(active ? palette.accent.opacity(0.28) : palette.cardBorder, lineWidth: 0.8)
                    )
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(active ? palette.accent : palette.inkMuted)
            }
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(active ? palette.inkPrimary : palette.inkMuted)
        }
        .frame(width: 72)
    }

    // MARK: - Server URL & Keychain Token Cards

    private func baseURLCard(baseURL: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("API 基础地址", systemImage: "globe")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                if isURLValid {
                    Label("格式有效", systemImage: "checkmark.circle.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.green)
                }
            }

            HStack(spacing: 8) {
                TextField("https://api.example.com", text: baseURL)
                    .font(.subheadline.monospaced())
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if !baseURL.wrappedValue.isEmpty {
                    Button {
                        baseURL.wrappedValue = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private func tokenCard(token: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("密钥令牌 (Bearer Token)", systemImage: "lock.shield")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text("系统钥匙串加密")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.accent.opacity(0.11), in: Capsule())
            }

            HStack(spacing: 8) {
                Group {
                    if revealToken {
                        TextField("可选，鉴权令牌", text: token)
                    } else {
                        SecureField("可选，存于系统钥匙串", text: token)
                    }
                }
                .font(.subheadline.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                Button {
                    revealToken.toggle()
                } label: {
                    Image(systemName: revealToken ? "eye.slash" : "eye")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(revealToken ? "隐藏令牌" : "显示令牌")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            CredentialStatusView(state: apiConfig.credentialState, palette: palette, retry: apiConfig.retryCredential)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    // MARK: - 2x2 REST Endpoint Health Matrix

    private struct EndpointSpec: Identifiable {
        let id: String
        let title: String
        let shortPath: String
        let fullPath: String
        let icon: String
    }

    private var endpointSpecs: [EndpointSpec] {
        [
            EndpointSpec(id: "search", title: "搜索", shortPath: "/books/search", fullPath: "GET /api/v1/books/search?q={keyword}", icon: "magnifyingglass"),
            EndpointSpec(id: "chapters", title: "目录", shortPath: "/books/{id}/chapters", fullPath: "GET /api/v1/books/{id}/chapters", icon: "list.bullet.rectangle"),
            EndpointSpec(id: "content", title: "正文", shortPath: "/chapters/{id}/content", fullPath: "GET /api/v1/chapters/{id}/content", icon: "doc.plaintext"),
            EndpointSpec(id: "comments", title: "段评", shortPath: "/chapters/{id}/comments", fullPath: "GET /api/v1/chapters/{id}/comments", icon: "bubble.left.and.text.bubble.right")
        ]
    }

    private var endpointHealthMatrixCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("标准 REST 接口约定（点击复制）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                if let copiedEndpoint {
                    Text("已复制 \(copiedEndpoint)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.accent)
                }
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(endpointSpecs) { spec in
                    Button {
                        UIPasteboard.general.string = spec.fullPath
                        withAnimation(AppMotion.snappy) {
                            copiedEndpoint = spec.title
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: spec.icon)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                Text(spec.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Circle()
                                    .fill(statusDotColor)
                                    .frame(width: 7, height: 7)
                            }

                            Text("GET \(spec.shortPath)")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(StudyCardPressStyle())
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    // MARK: - Connection Test

    private func runTest() async {
        apiConfig.flushCredentials()
        isTesting = true
        defer { isTesting = false }
        let clock = ContinuousClock()
        let start = clock.now
        let provider = CustomAPIProvider(config: apiConfig.snapshot)
        do {
            let result = try await provider.testConnection()
            let elapsed = start.duration(to: clock.now)
            let ms = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
            latencyMS = max(1, ms)
            testSucceeded = true
            testStatus = result
        } catch {
            latencyMS = nil
            testSucceeded = false
            testStatus = "失败：\(error.localizedDescription)"
        }
    }
}
