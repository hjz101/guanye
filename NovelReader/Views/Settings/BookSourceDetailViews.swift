import SwiftData
import SwiftUI

struct PasteBookSourceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    let onImport: (String) -> Void
    @State private var jsonText = ""

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text("粘贴单个或多个阅读 3.0 书源 JSON（支持数组 `[...]` 或单对象 `{...}`）")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal)

                TextEditor(text: $jsonText)
                    .font(.caption.monospaced())
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(palette.cardBorder, lineWidth: 1)
                    )
                    .padding(.horizontal)
            }
            .padding(.top, 12)
            .studyCanvas(palette)
            .navigationTitle("粘贴书源 JSON")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        onImport(jsonText)
                        dismiss()
                    }
                    .disabled(jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct BookSourceDetailDebugView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Bindable var record: BookSourceRecord
    var embeddedInSplitPane: Bool = false

    @State private var debugKeyword = "测试"
    @State private var debugSteps: [LegadoDebugStep] = []
    @State private var isDebugging = false
    @State private var jsonError: String?
    @State private var draftJSON = ""
    @State private var showAIDiagnosticSheet = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        Form {
            Section("基本信息") {
                LabeledContent("名称", value: record.name)
                LabeledContent("地址", value: record.sourceURL)
                Toggle("启用该书源", isOn: $record.enabled)
                    .tint(palette.accent)
                    .onChange(of: record.enabled) { _, _ in try? modelContext.save() }

                if let parsed = record.parsedSource,
                   (!parsed.parsedLoginUI.isEmpty || (parsed.loginUrl?.isEmpty == false)) {
                    NavigationLink {
                        BookSourceLoginView(source: parsed)
                    } label: {
                        Label("登录与书源设置（loginUi）", systemImage: "person.badge.key")
                            .foregroundStyle(palette.accent)
                    }
                }
            }
            .listRowBackground(palette.cardSurface)

            Section("单源调试器（搜索 → 目录 → 正文）") {
                HStack {
                    TextField("输入调试关键词", text: $debugKeyword)
                        .textInputAutocapitalization(.never)
                    Button("运行调试") {
                        Task { await runDebug() }
                    }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    .disabled(isDebugging || debugKeyword.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .onAppear {
                    if let checkKey = record.parsedSource?.ruleSearch?.checkKeyWord, !checkKey.isEmpty, debugKeyword == "测试" {
                        debugKeyword = checkKey
                    }
                }

                if isDebugging {
                    HStack {
                        ProgressView()
                            .tint(palette.accent)
                        Text("正在执行规则流水线...")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }
                }

                ForEach(debugSteps) { step in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: step.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(step.success ? palette.accent : palette.inkMuted)
                            Text(step.stage)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text("\(step.durationMs) ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                        }
                        Text(step.summary)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                        if !step.detail.isEmpty {
                            Text(step.detail)
                                .font(.caption2.monospaced())
                                .foregroundStyle(palette.inkMuted)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if record.parsedSource != nil {
                    Button {
                        showAIDiagnosticSheet = true
                    } label: {
                        Label("AI 智能诊断与一键修复规则", systemImage: "wand.and.stars")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
            .listRowBackground(palette.cardSurface)

            Section("原始书源配置") {
                DisclosureGroup("展开查看 / 编辑 JSON（\(record.rawJSON.count) 字符）") {
                    TextEditor(text: $draftJSON)
                        .font(.caption.monospaced())
                        .frame(minHeight: 240)

                    if let jsonError {
                        Text(jsonError)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                    }

                    Button("校验并保存修改") {
                        saveEditedJSON()
                    }
                    .foregroundStyle(palette.accent)
                }
            }
            .listRowBackground(palette.cardSurface)
        }
        .scrollContentBackground(.hidden)
        .studyCanvas(palette)
        .modifier(BookSourceDetailStandaloneChrome(isStandalone: !embeddedInSplitPane))
        .onAppear { if draftJSON.isEmpty { draftJSON = record.rawJSON } }
        .sheet(isPresented: $showAIDiagnosticSheet) {
            if let source = record.parsedSource {
                BookSourceAIDiagnosticSheet(
                    mode: .diagnose(source: source, debugSteps: debugSteps) { patched in
                        applyPatchedSource(patched)
                    }
                )
            }
        }
    }

    private func applyPatchedSource(_ patched: LegadoBookSource) {
        jsonError = nil
        record.sourceURL = patched.bookSourceUrl
        record.name = patched.bookSourceName
        record.groupName = patched.bookSourceGroup ?? ""
        record.enabled = patched.enabled
        record.rawJSON = patched.toPrettyJSONString()
        draftJSON = record.rawJSON
        record.updatedAt = .now
        debugSteps = []
        try? modelContext.save()
        LegadoUIBridge.shared.showToast("已应用 AI 修复补丁至「\(patched.bookSourceName)」，可点击运行全链路调试验证", long: true)
    }

    private func runDebug() async {
        guard let source = record.parsedSource else {
            jsonError = "当前 JSON 无法解析，请先修正后保存。"
            return
        }
        jsonError = nil
        isDebugging = true
        defer { isDebugging = false }
        let provider = LegadoProvider(source: source)
        debugSteps = await provider.runDebugPipeline(keyword: debugKeyword)
    }

    private func saveEditedJSON() {
        guard let data = draftJSON.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(LegadoBookSource.self, from: data) else {
            jsonError = "JSON 格式无效或缺少 bookSourceUrl / bookSourceName"
            return
        }
        jsonError = nil
        record.sourceURL = parsed.bookSourceUrl
        record.name = parsed.bookSourceName
        record.groupName = parsed.bookSourceGroup ?? ""
        record.enabled = parsed.enabled
        record.rawJSON = parsed.toPrettyJSONString()
        draftJSON = record.rawJSON
        record.updatedAt = .now
        try? modelContext.save()
    }
}

private struct BookSourceDetailStandaloneChrome: ViewModifier {
    let isStandalone: Bool

    func body(content: Content) -> some View {
        if isStandalone {
            content
                .navigationTitle("书源详情与调试")
                .navigationBarTitleDisplayMode(.inline)
                .hidesMainDock()
        } else {
            content
        }
    }
}
