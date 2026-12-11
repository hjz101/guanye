import SwiftUI

/// Liquid Glass workbench for AI-assisted Legado 3.0 book-source repair and URL draft generation.
struct BookSourceAIDiagnosticSheet: View {
    enum Mode {
        case diagnose(source: LegadoBookSource, debugSteps: [LegadoDebugStep], onApply: (LegadoBookSource) -> Void)
        case generate(onImportJSON: (String) -> Void)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let mode: Mode

    @State private var userErrorNote = ""
    @State private var siteURLText = ""
    @State private var sampleKeyword = ""
    @State private var isRunning = false
    @State private var errorMessage: String?
    @State private var diagnosis: BookSourceAIDiagnosis?
    @State private var generatedDraft: BookSourceAIGeneratedDraft?
    @State private var showFullJSON = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var navTitle: String {
        switch mode {
        case .diagnose: return "AI 书源诊断与修复"
        case .generate: return "AI 生成书源草稿"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    AnyView(inputCard)
                    if isRunning {
                        HStack(spacing: 10) {
                            ProgressView().tint(palette.accent)
                            Text("正在调用已配置的 AI 接口分析规则…")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .studyCard(palette, cornerRadius: 16)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(palette.accent)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studyCard(palette, cornerRadius: 16)
                    }
                    if let diagnosis {
                        AnyView(diagnosisResultView(diagnosis))
                    }
                    if let generatedDraft {
                        AnyView(generatedDraftView(generatedDraft))
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle(navTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch mode {
            case .diagnose(let source, let steps, _):
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .foregroundStyle(palette.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.bookSourceName)
                            .font(.headline)
                            .foregroundStyle(palette.inkPrimary)
                        Text(steps.isEmpty ? "建议先运行一次单源调试，AI 诊断会更精准" : "已附带 \(steps.count) 步单源调试日志")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                TextField("补充故障现象（选填，如：目录解析为空 / 正文有乱码）", text: $userErrorNote)
                    .textFieldStyle(.plain)
                    .padding(11)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(palette.inkPrimary)

                Button {
                    Task { await runAction() }
                } label: {
                    Label("开始 AI 智能诊断", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(isRunning)

            case .generate:
                Text("粘贴小说站首页或任意书籍详情页 URL，AI 将抓取页面结构生成可调试的 Legado 3.0 书源草稿。")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)

                TextField("https://example.com/", text: $siteURLText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .textFieldStyle(.plain)
                    .padding(11)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(palette.inkPrimary)

                TextField("测试搜索关键词（选填，如：诡秘）", text: $sampleKeyword)
                    .textFieldStyle(.plain)
                    .padding(11)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(palette.inkPrimary)

                Button {
                    Task { await runAction() }
                } label: {
                    Label("抓取结构并生成书源", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(isRunning || siteURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    @ViewBuilder
    private func diagnosisResultView(_ result: BookSourceAIDiagnosis) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("诊断结论")
                    .font(.headline)
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text(result.failedStage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(palette.accent.opacity(0.14), in: Capsule())
            }

            Text(result.summary)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkPrimary)

            Text("根因：\(result.rootCause)")
                .font(.footnote)
                .foregroundStyle(palette.inkSecondary)

            if !result.diffs.isEmpty {
                Divider().opacity(0.35)
                Text("拟修改字段（\(result.diffs.count) 处）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)

                ForEach(result.diffs) { diff in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(diff.fieldPath)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(palette.accent)
                        if !diff.beforeValue.isEmpty {
                            Text("- \(diff.beforeValue)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(3)
                        }
                        if !diff.afterValue.isEmpty {
                            Text("+ \(diff.afterValue)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(4)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            DisclosureGroup("查看完整修复后 JSON", isExpanded: $showFullJSON) {
                Text(result.patchedJSON)
                    .font(.caption2.monospaced())
                    .foregroundStyle(palette.inkSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(palette.inkSecondary)

            if case .diagnose(_, _, let onApply) = mode {
                Button {
                    onApply(result.patchedSource)
                    dismiss()
                } label: {
                    Label("一键应用补丁并保存", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    @ViewBuilder
    private func generatedDraftView(_ draft: BookSourceAIGeneratedDraft) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("草稿已就绪：\(draft.source.bookSourceName)")
                .font(.headline)
                .foregroundStyle(palette.inkPrimary)

            Text(draft.summary)
                .font(.footnote)
                .foregroundStyle(palette.inkSecondary)

            DisclosureGroup("预览生成的书源 JSON", isExpanded: $showFullJSON) {
                Text(draft.prettyJSON)
                    .font(.caption2.monospaced())
                    .foregroundStyle(palette.inkSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(palette.inkSecondary)

            if case .generate(let onImport) = mode {
                Button {
                    onImport(draft.prettyJSON)
                    dismiss()
                } label: {
                    Label("导入此草稿到书源库", systemImage: "square.and.arrow.down.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 18)
    }

    private func runAction() async {
        errorMessage = nil
        diagnosis = nil
        generatedDraft = nil
        isRunning = true
        defer { isRunning = false }

        do {
            switch mode {
            case .diagnose(let source, let steps, _):
                diagnosis = try await BookSourceAIDiagnosticService.diagnose(
                    source: source,
                    debugSteps: steps,
                    userErrorNote: userErrorNote
                )
            case .generate:
                generatedDraft = try await BookSourceAIDiagnosticService.generateDraft(
                    fromSiteURL: siteURLText,
                    sampleKeyword: sampleKeyword
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
