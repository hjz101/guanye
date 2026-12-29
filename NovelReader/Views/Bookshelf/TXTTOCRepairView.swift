import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct TXTTOCRepairView: View {
    private enum ToolTab: Int, CaseIterable {
        case rules = 0
        case encoding = 1
        case manualEdit = 2

        var title: String {
            switch self {
            case .rules: return "分章规则"
            case .encoding: return "编码重解码"
            case .manualEdit: return "合并与拆分"
            }
        }
    }

    let book: Book
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themes
    @Environment(TTSPlayer.self) private var player
    @State private var activeTab: ToolTab = .rules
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
                    StudyPageHeader(subtitle: book.title, title: "TXT 目录与编码修复", palette: palette)

                    Picker("修复模式", selection: $activeTab) {
                        ForEach(ToolTab.allCases, id: \.self) { tab in
                            Text(tab.title).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)

                    if activeTab == .rules {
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
                    } else if activeTab == .encoding {
                        TXTEncodingRepairPanel(book: book, palette: palette) { status in
                            message = status
                        }
                    } else {
                        TXTManualChapterEditorPanel(book: book, palette: palette) { status in
                            message = status
                        }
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
        .padding(18).lightweightStudySurface(palette)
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

// MARK: - TXT Encoding Re-Decode Panel

private struct TXTEncodingRepairPanel: View {
    let book: Book
    let palette: AppSkinPalette
    let onStatus: (String) -> Void

    @Environment(\.modelContext) private var context
    @Environment(TTSPlayer.self) private var player

    @State private var selectedEncoding: TXTTextEncodingOption = .gb18030
    @State private var previewSnippet: String = ""
    @State private var pickedRawFileURL: URL? = nil
    @State private var showRawFilePicker = false
    @State private var statusBanner: String? = nil

    private var hasOriginalRawFile: Bool {
        pickedRawFileURL != nil || FileManager.default.fileExists(atPath: LocalFileStorage.originalTXTRawURL(for: book.id).path)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("乱码编码重解码")
                .font(.bookSerif(size: 18, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)

            Text(hasOriginalRawFile
                 ? "切换下方编码可实时预览前 2 KB 正文，确认无乱码后点击应用，将自动重建目录。"
                 : "该书导入时间较早，本地未保留原始字节流。请先点「选择原 TXT 文件」再切换编码重解码。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)

            HStack(spacing: 10) {
                Picker("目标编码", selection: $selectedEncoding) {
                    ForEach(TXTTextEncodingOption.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 44)

                Spacer()

                Button {
                    showRawFilePicker = true
                } label: {
                    Label(pickedRawFileURL == nil ? "选择原 TXT 文件" : "已选新原文件", systemImage: "doc.badge.plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 40)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("解码预览（前 2 KB）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                ScrollView {
                    Text(previewSnippet.isEmpty ? "无法用当前编码预览，请尝试切换其他编码或重新选择原 TXT 文件。" : previewSnippet)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 150)
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let statusBanner {
                Text(statusBanner)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
            }

            Button("应用「\(selectedEncoding.displayName)」并重建目录") {
                applyEncoding()
            }
            .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
            .disabled(!hasOriginalRawFile && !FileManager.default.fileExists(atPath: LocalFileStorage.normalizedTXTURL(for: book.id).path))
        }
        .padding(18)
        .studyCard(palette)
        .onAppear { refreshPreview() }
        .onChange(of: selectedEncoding) { _, _ in refreshPreview() }
        .onChange(of: pickedRawFileURL) { _, _ in refreshPreview() }
        .fileImporter(
            isPresented: $showRawFilePicker,
            allowedContentTypes: [.plainText, .text, .data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                pickedRawFileURL = url
            }
        }
    }

    private func refreshPreview() {
        if let picked = pickedRawFileURL {
            let accessed = picked.startAccessingSecurityScopedResource()
            defer { if accessed { picked.stopAccessingSecurityScopedResource() } }
            previewSnippet = LocalTXTProvider.previewDecodedSnippet(from: picked, encoding: selectedEncoding) ?? ""
            return
        }
        let raw = LocalFileStorage.originalTXTRawURL(for: book.id)
        let target = FileManager.default.fileExists(atPath: raw.path)
            ? raw
            : LocalFileStorage.normalizedTXTURL(for: book.id)
        previewSnippet = LocalTXTProvider.previewDecodedSnippet(from: target, encoding: selectedEncoding) ?? ""
    }

    private func applyEncoding() {
        do {
            let count = try LocalTXTProvider.redecodeTXTBook(
                book,
                encoding: selectedEncoding,
                externalSourceURL: pickedRawFileURL,
                modelContext: context,
                player: player
            )
            let msg = "已使用 \(selectedEncoding.displayName) 重新解码并重建 \(count) 章目录。"
            statusBanner = msg
            onStatus(msg)
        } catch {
            statusBanner = "重解码失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - TXT Manual Chapter Merge & Split Panel

private struct SplitChapterSheetItem: Identifiable {
    var id: Int { chapter.index }
    let chapter: ChapterMeta
}

private struct TXTManualChapterEditorPanel: View {
    let book: Book
    let palette: AppSkinPalette
    let onStatus: (String) -> Void

    @Environment(\.modelContext) private var context
    @Environment(TTSPlayer.self) private var player

    @State private var searchText = ""
    @State private var splitTarget: SplitChapterSheetItem? = nil
    @State private var statusBanner: String? = nil

    private var sortedMetas: [ChapterMeta] {
        book.chapters
            .sorted { $0.index < $1.index }
            .map { ChapterMeta(index: $0.index, title: $0.title, url: $0.url, byteOffset: $0.byteOffset, byteLength: $0.byteLength) }
    }

    private var filteredMetas: [ChapterMeta] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sortedMetas }
        return sortedMetas.filter { $0.title.lowercased().contains(q) || "\($0.index + 1)".contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("手工合并与拆分章节")
                    .font(.bookSerif(size: 18, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("共 \(sortedMetas.count) 章")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.inkSecondary)
            }

            Text("遇到误分章可点「向上合并」归入上一章；遇到多章粘连可点「拆分」在指定段落处切分新章。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)

            TextField("筛选章节名或序号…", text: $searchText)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            if let statusBanner {
                Text(statusBanner)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
            }

            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(filteredMetas, id: \.index) { chapter in
                    HStack(spacing: 8) {
                        Text(String(format: "%02d", chapter.index + 1))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 28, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(chapter.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                            Text("\(ByteCountFormatter.string(fromByteCount: Int64(chapter.byteLength), countStyle: .file))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                        }

                        Spacer(minLength: 4)

                        if chapter.index > 0 {
                            Button("向上合并") {
                                mergeChapter(at: chapter.index)
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 40)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .buttonStyle(.plain)
                        }

                        Button("拆分") {
                            splitTarget = SplitChapterSheetItem(chapter: chapter)
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 40)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 6)
                    Divider().opacity(0.2)
                }
            }
        }
        .padding(18)
        .lightweightStudySurface(palette)
        .sheet(item: $splitTarget) { item in
            TXTChapterSplitPickerSheet(
                book: book,
                chapter: item.chapter,
                palette: palette
            ) { utf8Offset, newTitle in
                splitChapter(at: item.chapter.index, utf8Offset: utf8Offset, newTitle: newTitle)
            }
        }
    }

    private func mergeChapter(at index: Int) {
        guard let merged = LocalTXTProvider.mergeChapterWithPrevious(in: sortedMetas, at: index) else { return }
        do {
            try LocalTXTProvider.applyManualChapterStructure(merged, to: book, modelContext: context, player: player)
            let msg = "已将第 \(index + 1) 章合并至上一章，当前共 \(merged.count) 章。"
            statusBanner = msg
            onStatus(msg)
        } catch {
            statusBanner = "合并失败：\(error.localizedDescription)"
        }
    }

    private func splitChapter(at index: Int, utf8Offset: Int, newTitle: String) {
        guard let split = LocalTXTProvider.splitChapter(
            in: sortedMetas,
            at: index,
            utf8OffsetInChapter: utf8Offset,
            newChapterTitle: newTitle
        ) else { return }
        do {
            try LocalTXTProvider.applyManualChapterStructure(split, to: book, modelContext: context, player: player)
            let msg = "已在第 \(index + 1) 章拆出新章「\(newTitle)」，当前共 \(split.count) 章。"
            statusBanner = msg
            onStatus(msg)
        } catch {
            statusBanner = "拆分失败：\(error.localizedDescription)"
        }
    }
}

private struct TXTChapterSplitPickerSheet: View {
    let book: Book
    let chapter: ChapterMeta
    let palette: AppSkinPalette
    let onConfirmSplit: (Int, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [TXTChapterSplitCandidate] = []
    @State private var selectedOffset: Int? = nil
    @State private var newChapterTitle: String = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField("新章节标题（留空默认取所选首行）", text: $newChapterTitle)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                if candidates.isEmpty {
                    Text("本章段落过少，无法拆分。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                        .padding(16)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(candidates) { cand in
                                let isSelected = selectedOffset == cand.utf8OffsetInChapter
                                Button {
                                    selectedOffset = cand.utf8OffsetInChapter
                                    if newChapterTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        newChapterTitle = String(cand.preview.prefix(24))
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(isSelected ? palette.accent : palette.inkMuted)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("从第 \(cand.paragraphIndex + 1) 段起拆为新章")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(palette.inkSecondary)
                                            Text(cand.preview)
                                                .font(.caption)
                                                .foregroundStyle(palette.inkPrimary)
                                                .lineLimit(2)
                                        }
                                        Spacer()
                                    }
                                    .padding(12)
                                    .background(
                                        isSelected ? palette.accent.opacity(0.12) : palette.cardElevated,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
            .groupedStudyCanvas(palette)
            .navigationTitle("拆分「\(chapter.title)」")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认拆分") {
                        if let offset = selectedOffset {
                            let title = newChapterTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            onConfirmSplit(offset, title.isEmpty ? "第 \(chapter.index + 2) 章" : title)
                            dismiss()
                        }
                    }
                    .disabled(selectedOffset == nil)
                }
            }
            .task {
                candidates = LocalTXTProvider.paragraphSplitCandidates(for: chapter, bookID: book.id)
            }
        }
    }
}
