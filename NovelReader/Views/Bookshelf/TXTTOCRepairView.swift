import SwiftData
import SwiftUI

struct TXTTOCRepairView: View {
    let book: Book
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themes
    @Environment(TTSPlayer.self) private var player
    @State private var selection = 0
    @State private var expression = ""
    @State private var preview: TXTRepairPreview?
    @State private var scanTask: Task<Void, Never>?
    @State private var generation = UUID()
    @State private var isScanning = false
    @State private var message: String?
    @State private var activeIssue: TXTRepairIssue?
    @State private var showApplyConfirmation = false
    private var palette: AppSkinPalette { themes.resolvedPalette(colorScheme: colorScheme) }
    private var rule: TXTChapterRule {
        switch selection {
        case 1: .chinese
        case 2: .english
        case 3: .custom(expression)
        default: .automatic
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StudyPageHeader(subtitle: book.title, title: "修复目录", palette: palette)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("分章规则").font(.bookSerif(size: 18, weight: .semibold))
                        Picker("分章规则", selection: $selection) {
                            Text("自动识别").tag(0)
                            Text("中文章节").tag(1)
                            Text("英文 Chapter").tag(2)
                            Text("自定义正则").tag(3)
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("toc-rule")
                        if selection == 3 {
                            TextField("逐标题行匹配的表达式", text: $expression)
                                .font(.system(.body, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("toc-expression")
                            Text("最多 512 个字符，仅一行；匹配成功时以整行作为章名。超过 1024 字符的正文行不作为标题候选。")
                                .font(.caption).foregroundStyle(palette.inkSecondary)
                        }
                        Text("预览不会修改原目录或标记。原 TXT 文件始终保留。")
                            .font(.subheadline).foregroundStyle(palette.inkSecondary)
                        if isScanning {
                            HStack {
                                ProgressView("正在扫描与定位…")
                                Spacer()
                                Button("取消扫描", action: cancel).accessibilityIdentifier("toc-cancel-scan")
                            }
                        } else {
                            Button("预览新目录", action: scan)
                                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                                .accessibilityIdentifier("toc-preview")
                        }
                    }
                    .padding(18).studyCard(palette)
                    if let message {
                        Text(message).font(.subheadline).foregroundStyle(palette.accent)
                            .padding(18).frame(maxWidth: .infinity, alignment: .leading).studyCard(palette)
                    }
                    if let preview {
                        previewContent(preview)
                    } else if !isScanning {
                        Text("选择识别规则后预览完整目录；需要重新定位的旧标记会集中列出。")
                            .font(.subheadline).foregroundStyle(palette.inkSecondary).padding(18).studyCard(palette)
                    }
                }
                .padding(18)
            }
            .foregroundStyle(palette.inkPrimary)
            .studyCanvas(palette)
            .tint(palette.accent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .onChange(of: selection) { _, _ in invalidate() }
            .onChange(of: expression) { _, _ in invalidate() }
            .onAppear {
                if let rule = book.txtChapterConfiguration?.rule {
                    switch rule {
                    case .automatic: selection = 0
                    case .chinese: selection = 1
                    case .english: selection = 2
                    case .custom(let pattern): expression = pattern; selection = 3
                    }
                }
            }
            .onDisappear { cancel() }
            .sheet(item: $activeIssue) { issue in
                if let preview {
                    TXTRepairResolutionView(issue: issue, preview: preview) { anchor in
                        self.preview?.resolve(issue.id, with: anchor)
                    }
                }
            }
            .confirmationDialog("应用新的目录与全部定位？", isPresented: $showApplyConfirmation, titleVisibility: .visible) {
                Button("应用修复", action: apply)
            } message: {
                Text("本书播放将停止，目录与标记会一起保存。保存失败时恢复原目录。")
            }
        }
    }

    private func previewContent(_ preview: TXTRepairPreview) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("\(preview.snapshot.chapters.count) → \(preview.chapters.count) 章")
                    .font(.system(.title3, design: .monospaced).weight(.semibold))
                Spacer()
                Text("\(preview.records.count) 处定位").font(.caption.monospacedDigit())
            }
            if !preview.issues.isEmpty {
                Text("疑难定位 · 待确认 \(preview.unresolvedCount) 项")
                    .font(.bookSerif(size: 18, weight: .semibold))
                    .accessibilityIdentifier("toc-unresolved-count")
                ForEach(preview.issues) { issue in
                    Button { activeIssue = issue } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(issue.record.chapterTitle.isEmpty ? "原第 \(issue.record.chapterIndex + 1) 章" : issue.record.chapterTitle)
                                    .font(.bookSerif(size: 16, weight: .semibold))
                                Spacer()
                                Image(systemName: preview.destination(issue.record) == nil ? "questionmark.circle" : "checkmark.circle")
                            }
                            Text(issue.record.excerpt.isEmpty ? "阅读位置" : issue.record.excerpt).lineLimit(3)
                            if !issue.record.note.isEmpty { Text(issue.record.note).font(.caption) }
                            Text(issue.reason).font(.caption).foregroundStyle(palette.inkSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityIdentifier("toc-issue-\(issue.id)")
                    .padding(14).studyCard(palette)
                }
            }
            Text("受影响标记").font(.bookSerif(size: 18, weight: .semibold))
            ForEach(preview.records) { record in
                HStack(alignment: .top) {
                    Text(record.note.isEmpty ? (record.excerpt.isEmpty ? "阅读位置" : record.excerpt) : record.note).lineLimit(3)
                    Spacer(minLength: 12)
                    if let target = preview.resolvedChapter(for: record) {
                        Text("第 \(target.index + 1) 章" + (record.kind == .chapterReview ? " · 章评" : ""))
                            .font(.caption.monospacedDigit()).foregroundStyle(palette.inkSecondary)
                    } else { Text("待定位").font(.caption).foregroundStyle(palette.accent) }
                }
            }
            Text("完整新目录").font(.bookSerif(size: 18, weight: .semibold))
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(preview.chapters, id: \.index) { chapter in
                    HStack(alignment: .top, spacing: 12) {
                        Text(String(format: "%02d", chapter.index + 1)).font(.caption.monospacedDigit()).foregroundStyle(palette.inkMuted)
                        Text(chapter.title).font(.bookSerif(size: 16, weight: .medium))
                        Spacer()
                    }
                    .padding(.vertical, 10)
                }
            }
            Button("应用新目录") { showApplyConfirmation = true }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(!preview.canApply)
                .accessibilityIdentifier("toc-apply")
            if !preview.canApply { Text("全部疑难项明确定位后可应用。没有记录会被删除。")
                    .font(.caption).foregroundStyle(palette.inkSecondary) }
        }
        .padding(18).studyCard(palette)
    }

    private func scan() {
        cancel()
        message = nil
        preview = nil
        isScanning = true
        let token = UUID()
        generation = token
        let selectedRule = rule
        scanTask = Task {
            do {
                let result = try await TXTTOCRepair.preview(book: book, context: context, settings: settings, rule: selectedRule)
                guard !Task.isCancelled, generation == token else { return }
                preview = result
            } catch is CancellationError { }
            catch { if generation == token { message = error.localizedDescription } }
            if generation == token { isScanning = false; scanTask = nil }
        }
    }
    private func cancel() { generation = UUID(); scanTask?.cancel(); scanTask = nil; isScanning = false }
    private func invalidate() { cancel(); preview = nil; message = nil }
    private func apply() {
        guard let preview else { return }
        do { try TXTTOCRepair.apply(preview, to: book, context: context, settings: settings, player: player); dismiss() }
        catch { message = error.localizedDescription; self.preview = nil }
    }
}

struct TXTRepairResolutionView: View {
    let issue: TXTRepairIssue
    let preview: TXTRepairPreview
    let onResolve: (TXTSourceAnchor) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(ThemeManager.self) private var themes
    @State private var chapter = 0
    @State private var kind: BookmarkPositionKind = .textUTF16
    private var palette: AppSkinPalette { themes.resolvedPalette(colorScheme: scheme) }
    private var originalPosition: String {
        switch issue.record.kind {
        case .chapterReview: "原章评"
        case .paragraphNote: "原第 \(issue.record.offset + 1) 段"
        default: "原" + (issue.record.positionKind?.label ?? "未知类型位置") + " · \(issue.record.offset)"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StudyPageHeader(subtitle: "原第 \(issue.record.chapterIndex + 1) 章 · \(issue.record.chapterTitle)", title: "确认标记位置", palette: palette)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(issue.record.excerpt.isEmpty ? "阅读位置" : issue.record.excerpt).font(.bookSerif(size: 17, weight: .medium))
                        if !issue.record.note.isEmpty { Text(issue.record.note) }
                        Text(originalPosition)
                            .font(.caption.monospacedDigit()).foregroundStyle(palette.inkSecondary)
                        Text(issue.reason).font(.subheadline).foregroundStyle(palette.inkSecondary)
                    }.padding(18).studyCard(palette)
                    ForEach(issue.candidates) { candidate in
                        Button(candidate.label) { select(candidate.anchor) }
                            .font(.subheadline).padding(14).frame(maxWidth: .infinity, alignment: .leading).studyCard(palette)
                    }
                    Text("手动选择新章节与段落").font(.bookSerif(size: 18, weight: .semibold))
                    Picker("新章节", selection: $chapter) {
                        ForEach(preview.chapters, id: \.index) { Text($0.title).tag($0.index) }
                    }.pickerStyle(.menu).accessibilityIdentifier("toc-resolution-chapter")
                    if issue.record.kind == .bookmark {
                        Picker("位置含义", selection: $kind) {
                            Text("正文位置").tag(BookmarkPositionKind.textUTF16)
                            Text("朗读段落").tag(BookmarkPositionKind.ttsParagraph)
                        }.pickerStyle(.segmented).accessibilityIdentifier("toc-resolution-kind")
                    }
                    ForEach(preview.manualCandidates(chapterIndex: chapter, positionKind: kind)) { candidate in
                        Button { select(candidate.anchor) } label: {
                            Text(candidate.label).font(.bookSerif(size: 16, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(14).studyCard(palette)
                            .accessibilityIdentifier("toc-manual-\(chapter)-\(candidate.anchor.confirmedParagraph ?? -1)")
                    }
                    if issue.record.kind == .chapterReview, let selected = preview.chapters.first(where: { $0.index == chapter }) {
                        Button("归入本章并保留章评") { select(TXTSourceAnchor(absoluteUTF8: Int(selected.byteOffset), positionKind: .textUTF16)) }
                            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    }
                }.padding(18)
            }
            .foregroundStyle(palette.inkPrimary).tint(palette.accent).studyCanvas(palette)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("返回") { dismiss() } } }
            .onAppear { kind = issue.record.positionKind == .ttsParagraph ? .ttsParagraph : .textUTF16 }
        }
    }
    private func select(_ anchor: TXTSourceAnchor) { onResolve(anchor); dismiss() }
}
