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
    @State private var testKeyword = "凡人"
    @State private var siteURLText = ""
    @State private var sampleKeyword = ""
    @State private var isRunning = false
    @State private var progressMessage = "正在调用已配置的 AI 接口分析规则…"
    @State private var errorMessage: String?
    @State private var diagnosis: BookSourceAIDiagnosis?
    @State private var generatedDraft: BookSourceAIGeneratedDraft?
    @State private var isVerifyingPatch = false
    @State private var verificationSteps: [LegadoDebugStep] = []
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
                            Text(progressMessage)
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
                            .foregroundStyle(palette.destructiveInk)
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
                        Text(steps.isEmpty ? "将自动先跑单源调试并抓取故障页真实 HTML 给 AI" : "已附带 \(steps.count) 步调试日志，并同步抓取页面真实 HTML")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                }

                HStack(spacing: 8) {
                    Text("测试词")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    TextField("凡人", text: $testKeyword)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(palette.inkPrimary)
                }

                TextField("补充故障现象（选填，如：目录解析为空 / 正文有乱码）", text: $userErrorNote)
                    .textFieldStyle(.plain)
                    .padding(11)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(palette.inkPrimary)

                Button {
                    Task { await runAction() }
                } label: {
                    Label("开始 AI 实网诊断", systemImage: "sparkles")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(isRunning || isVerifyingPatch)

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

            if let probeSummary = result.probedURLSummary {
                Label(probeSummary, systemImage: "network")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(2)
            }

            Text(result.summary)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkPrimary)

            Text("根因：\(result.rootCause)")
                .font(.footnote)
                .foregroundStyle(palette.inkSecondary)

            if result.diffs.isEmpty {
                Label("AI 未提出实质字段改动，站点可能需登录/过盾或域名已失效，可补充报错现象后重试。", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Divider().opacity(0.35)
                Text("拟修改字段（\(result.diffs.count) 处，未修改脚本与登录配置已安全保留）")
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

            if !verificationSteps.isEmpty {
                Divider().opacity(0.35)
                Text("补丁实测结果")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
                ForEach(verificationSteps) { step in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Image(systemName: step.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(step.success ? palette.accent : palette.destructiveInk)
                            Text("\(step.stage) · \(step.summary)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Text("\(step.durationMs)ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                        }
                        if !step.detail.isEmpty {
                            Text(step.detail)
                                .font(.caption2.monospaced())
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(3)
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

            if case .diagnose(_, _, let onApply) = mode, !result.diffs.isEmpty {
                HStack(spacing: 10) {
                    Button {
                        Task { await verifyPatchedSource(result.patchedSource) }
                    } label: {
                        HStack(spacing: 6) {
                            if isVerifyingPatch {
                                ProgressView().controlSize(.small).tint(palette.accent)
                            } else {
                                Image(systemName: "play.circle.fill")
                            }
                            Text(isVerifyingPatch ? "验证中…" : "试跑验证补丁")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(palette.accent.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isRunning || isVerifyingPatch)

                    if !verificationSteps.isEmpty && verificationSteps.contains(where: { !$0.success }) {
                        Button {
                            Task { await refineWithVerificationFailure(patchedSource: result.patchedSource) }
                        } label: {
                            Label("二轮精修", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isRunning || isVerifyingPatch)
                    }
                }

                Button {
                    onApply(result.patchedSource)
                    dismiss()
                } label: {
                    Label("一键应用补丁并保存", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(isRunning || isVerifyingPatch)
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
        verificationSteps = []
        isRunning = true
        progressMessage = "正在准备诊断…"
        defer { isRunning = false }

        do {
            switch mode {
            case .diagnose(let source, let steps, _):
                diagnosis = try await BookSourceAIDiagnosticService.diagnose(
                    source: source,
                    debugSteps: steps,
                    userErrorNote: userErrorNote,
                    testKeyword: testKeyword
                ) { status in
                    progressMessage = status
                }
            case .generate:
                progressMessage = "正在抓取网页结构并生成书源…"
                generatedDraft = try await BookSourceAIDiagnosticService.generateDraft(
                    fromSiteURL: siteURLText,
                    sampleKeyword: sampleKeyword
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func verifyPatchedSource(_ patched: LegadoBookSource) async {
        isVerifyingPatch = true
        verificationSteps = []
        defer { isVerifyingPatch = false }
        let kw = testKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "凡人" : testKeyword
        let provider = LegadoProvider(source: patched)
        verificationSteps = await provider.runDebugPipeline(keyword: kw)
    }

    private func refineWithVerificationFailure(patchedSource: LegadoBookSource) async {
        errorMessage = nil
        isRunning = true
        progressMessage = "正在结合试跑失败日志进行二轮精修…"
        defer { isRunning = false }

        let prevSteps = verificationSteps
        verificationSteps = []
        do {
            diagnosis = try await BookSourceAIDiagnosticService.diagnose(
                source: patchedSource,
                debugSteps: prevSteps,
                userErrorNote: userErrorNote.isEmpty ? "上一轮补丁试跑仍失败，请根据新的调试日志和页面 DOM 进一步修正" : userErrorNote,
                testKeyword: testKeyword
            ) { status in
                progressMessage = status
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
