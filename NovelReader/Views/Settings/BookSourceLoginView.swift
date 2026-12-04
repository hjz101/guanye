import SwiftUI

/// Dynamically renders Legado 3.0 `loginUi` JSON forms (text/password inputs + JS action buttons)
/// and executes actions inside the source's `jsLib` + `loginUrl` sandbox.
struct BookSourceLoginView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    let source: LegadoBookSource

    @State private var formValues: [String: String] = [:]
    @State private var isRunningAction = false
    @State private var lastActionOutput: String?
    @State private var uiBridge = LegadoUIBridge.shared

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var uiItems: [LegadoLoginUIItem] {
        source.parsedLoginUI
    }

    private var inputItems: [LegadoLoginUIItem] {
        uiItems.filter { $0.type == "text" || $0.type == "password" }
    }

    private var buttonItems: [LegadoLoginUIItem] {
        uiItems.filter { $0.type == "button" }
    }

    var body: some View {
        Form {
            if let comment = source.bookSourceComment, !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section("书源说明") {
                    Text(comment)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !inputItems.isEmpty {
                Section("账号与配置项") {
                    ForEach(inputItems) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if item.type == "password" {
                                SecureField(item.name, text: binding(for: item.name))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            } else {
                                TextField(item.name, text: binding(for: item.name))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    Button {
                        Task { await saveFormAndRunLogin() }
                    } label: {
                        HStack {
                            Spacer()
                            Label("保存配置", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                    }
                    .disabled(isRunningAction)
                }
            }

            if !buttonItems.isEmpty {
                Section("操作面板") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(buttonItems) { item in
                            Button {
                                guard let action = item.action, !action.isEmpty else { return }
                                Task { await runAction(action, label: item.name) }
                            } label: {
                                Text(item.name)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isRunningAction)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } else if let loginUrl = source.loginUrl, loginUrl.lowercased().hasPrefix("http") {
                Section("网页登录") {
                    Button("在内置浏览器中打开登录页") {
                        uiBridge.openBrowser(url: loginUrl, title: source.bookSourceName)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            if isRunningAction {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在执行脚本...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let lastActionOutput, !lastActionOutput.isEmpty {
                Section("执行结果") {
                    Text(lastActionOutput)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }

            if !uiBridge.recentLogs.isEmpty {
                Section {
                    ForEach(Array(uiBridge.recentLogs.suffix(12).enumerated()), id: \.offset) { _, log in
                        Text(log)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    HStack {
                        Text("运行日志")
                        Spacer()
                        Button("清空") { uiBridge.clearLogs() }
                            .font(.caption2)
                    }
                }
            }
        }
        .tint(palette.accent)
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .navigationTitle("登录与书源配置")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onAppear {
            loadSavedFormValues()
        }
    }

    private func binding(for key: String) -> Binding<String> {
        Binding(
            get: { formValues[key] ?? "" },
            set: { formValues[key] = $0 }
        )
    }

    private func loadSavedFormValues() {
        let saved = LegadoRuntimeStore.shared.getLoginInfoMap(sourceKey: source.bookSourceUrl)
        var merged = saved
        for item in inputItems where merged[item.name] == nil {
            merged[item.name] = ""
        }
        formValues = merged
    }

    private func saveFormAndRunLogin() async {
        isRunningAction = true
        lastActionOutput = nil
        defer { isRunningAction = false }

        if let data = try? JSONSerialization.data(withJSONObject: formValues),
           let jsonStr = String(data: data, encoding: .utf8) {
            LegadoRuntimeStore.shared.putLoginInfo(jsonStr, sourceKey: source.bookSourceUrl)
        }

        if let loginUrl = source.loginUrl, loginUrl.contains("function login(") {
            let provider = LegadoProvider(source: source)
            do {
                let output = try await provider.executeLoginAction(action: "login()", formValues: formValues)
                lastActionOutput = output.isEmpty ? "配置已保存" : output
            } catch {
                lastActionOutput = "配置已保存（login() 提示：\(error.localizedDescription)）"
            }
        } else {
            lastActionOutput = "配置已保存"
        }
    }

    private func runAction(_ action: String, label: String) async {
        isRunningAction = true
        lastActionOutput = nil
        defer { isRunningAction = false }

        // Save current form values so `source.getLoginInfo()` / `getLoginInfoMap()` see latest input
        if let data = try? JSONSerialization.data(withJSONObject: formValues),
           let jsonStr = String(data: data, encoding: .utf8) {
            LegadoRuntimeStore.shared.putLoginInfo(jsonStr, sourceKey: source.bookSourceUrl)
        }

        let provider = LegadoProvider(source: source)
        do {
            let output = try await provider.executeLoginAction(action: action, formValues: formValues)
            lastActionOutput = output.isEmpty ? "「\(label)」执行完成" : output
        } catch {
            lastActionOutput = "「\(label)」执行失败：\(error.localizedDescription)"
        }
    }
}
