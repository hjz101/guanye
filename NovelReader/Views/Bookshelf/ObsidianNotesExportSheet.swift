import SwiftData
import SwiftUI
import UIKit

struct ObsidianNotesExportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let books: [Book]
    let allNotes: [LocalReaderNote]
    let preselectedBookID: UUID?

    @State private var selectedBookID: UUID? = nil
    @State private var options = ObsidianExportOptions()
    @State private var exportedURL: URL? = nil
    @State private var statusMessage: String? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePayloads: [ObsidianBookExportPayload] {
        let targetBooks: [Book]
        if let selectedBookID {
            targetBooks = books.filter { $0.id == selectedBookID }
        } else {
            targetBooks = books
        }

        let allClues = ForeshadowingStore.shared.clues
        let allVocab = VocabularyStore.shared.entries

        return targetBooks.compactMap { book in
            let bookNotes = allNotes
                .filter { $0.bookID == book.id }
                .sorted { $0.createdAt > $1.createdAt }
                .map {
                    ObsidianBookExportPayload.NoteItem(
                        chapterTitle: $0.chapterTitle,
                        excerpt: $0.paragraphExcerpt,
                        content: $0.content,
                        createdAt: $0.createdAt
                    )
                }
            let bookClues = allClues.filter { $0.bookID == book.id }
            let bookVocab = allVocab.filter { $0.bookTitle == book.title }
            let bookChars = BookCharacterStore.entries(
                bookID: book.id,
                throughChapterIndex: max(book.currentChapterIndex, book.totalChapters),
                in: modelContext
            ).map {
                ObsidianBookExportPayload.CharacterItem(
                    name: $0.name,
                    aliases: $0.aliases,
                    summary: $0.summary
                )
            }
            let ceiling = max(book.currentChapterIndex, book.totalChapters)
            let bookDigests = AICompanionMemoryStore.shared
                .digests(for: book.id, throughChapterIndex: ceiling)
                .map { ObsidianBookExportPayload.PlotDigestItem(rangeLabel: $0.rangeLabel, summary: $0.summary) }
            let bookCodex = WorldbuildingCodexStore.shared
                .entries(for: book.id)
                .map {
                    ObsidianBookExportPayload.WorldbuildingItem(
                        categoryName: $0.category.displayName,
                        name: $0.name,
                        summary: $0.summary
                    )
                }
            let bookAIHighlights: [ObsidianBookExportPayload.AIHighlightItem] = AICompanionMemoryStore.shared
                .sessions(for: book.id)
                .prefix(5)
                .compactMap { session in
                    guard let answer = session.turns.last(where: { $0.role == .assistant && !$0.displayText.isEmpty })?.displayText else {
                        return nil
                    }
                    let question = session.turns.first(where: { $0.role == .user })?.displayText ?? ""
                    return ObsidianBookExportPayload.AIHighlightItem(
                        title: session.title,
                        question: question,
                        answer: answer
                    )
                }

            let payload = ObsidianBookExportPayload(
                bookID: book.id,
                title: book.title,
                author: book.author,
                statusLabel: book.readingStatus.displayName,
                progressPercent: Int(book.readingProgress * 100),
                shelfGroup: book.shelfGroup,
                notes: bookNotes,
                clues: bookClues,
                vocabEntries: bookVocab,
                characters: bookChars,
                plotDigests: bookDigests,
                worldbuilding: bookCodex,
                aiHighlights: bookAIHighlights
            )
            return payload.totalItemCount > 0 ? payload : nil
        }
    }

    private var previewMarkdown: String {
        guard let first = activePayloads.first else {
            return "当前范围内暂无可导出的划线、伏笔、人物或生词。"
        }
        return ObsidianNotesExportService.renderBookMarkdown(payload: first, options: options)
    }

    var body: some View {
        NavigationStack {
            List {
                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .studyListRow(palette)
                    }
                }

                Section("导出范围") {
                    Picker("目标藏书", selection: $selectedBookID) {
                        Text("全部有笔记的藏书（\(books.count) 册）").tag(UUID?.none)
                        ForEach(books) { book in
                            Text("《\(book.title)》").tag(Optional(book.id))
                        }
                    }
                    .studyListRow(palette)

                    HStack {
                        Text("待导出书籍")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Text("\(activePayloads.count) 本 · 共 \(activePayloads.reduce(0) { $0 + $1.totalItemCount }) 条记录")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(palette.accent)
                    }
                    .studyListRow(palette)
                }

                Section("Obsidian / Notion 模板配置") {
                    Toggle("包含 YAML Frontmatter 元数据", isOn: $options.includeYAMLFrontmatter)
                        .tint(palette.accent)
                        .studyListRow(palette)
                    Toggle("包含划线摘录与批注", isOn: $options.includeHighlightsAndNotes)
                        .tint(palette.accent)
                        .studyListRow(palette)
                    Toggle("包含伏笔与线索本", isOn: $options.includeForeshadowing)
                        .tint(palette.accent)
                        .studyListRow(palette)
                    Toggle("包含人物志档案", isOn: $options.includeCharacters)
                        .tint(palette.accent)
                        .studyListRow(palette)
                    Toggle("包含生词本", isOn: $options.includeVocabulary)
                        .tint(palette.accent)
                        .studyListRow(palette)
                    Toggle("包含 AI 伴读记忆与问答", isOn: $options.includeAICompanionMemory)
                        .tint(palette.accent)
                        .studyListRow(palette)

                    HStack {
                        Text("YAML 标签前缀")
                            .font(.subheadline)
                        Spacer()
                        TextField("reading/guanye", text: $options.tagPrefix)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .studyListRow(palette)
                }

                Section("导出动作") {
                    Button {
                        exportSingleOrMergedMarkdown()
                    } label: {
                        Label(
                            activePayloads.count <= 1 ? "导出规范 Markdown（.md）" : "导出合并 Markdown（.md）",
                            systemImage: "doc.text"
                        )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    }
                    .disabled(activePayloads.isEmpty)
                    .studyListRow(palette)

                    Button {
                        exportObsidianZip()
                    } label: {
                        Label("打包为 Obsidian 笔记库（一书一文件 .zip）", systemImage: "archivebox")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                    }
                    .disabled(activePayloads.isEmpty)
                    .studyListRow(palette)

                    Button {
                        let combined = activePayloads
                            .map { ObsidianNotesExportService.renderBookMarkdown(payload: $0, options: options) }
                            .joined(separator: "\n\n")
                        UIPasteboard.general.string = combined
                        statusMessage = "已复制 \(activePayloads.count) 本书的结构化 Markdown 到剪贴板"
                    } label: {
                        Label("一键复制全部 Markdown", systemImage: "doc.on.clipboard")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .disabled(activePayloads.isEmpty)
                    .studyListRow(palette)
                }

                Section("实时预览（首本）") {
                    Text(previewMarkdown)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(22)
                        .textSelection(.enabled)
                        .studyListRow(palette)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("Obsidian / Markdown 结构化导出")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                selectedBookID = preselectedBookID
            }
            .sheet(isPresented: Binding(
                get: { exportedURL != nil },
                set: { if !$0 { exportedURL = nil } }
            )) {
                if let url = exportedURL {
                    NotesActivityShareSheet(items: [url])
                }
            }
        }
    }

    private func exportSingleOrMergedMarkdown() {
        let payloads = activePayloads
        guard !payloads.isEmpty else { return }
        let content = payloads
            .map { ObsidianNotesExportService.renderBookMarkdown(payload: $0, options: options) }
            .joined(separator: "\n\n")
        let baseName = payloads.count == 1 ? "\(payloads[0].title)-Obsidian笔记" : "观页书房结构化笔记"
        do {
            exportedURL = try ObsidianNotesExportService.writeSingleMarkdownFile(content: content, filenameBase: baseName)
            statusMessage = "已生成 \(baseName).md"
        } catch {
            statusMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    private func exportObsidianZip() {
        let payloads = activePayloads
        guard !payloads.isEmpty else { return }
        do {
            exportedURL = try ObsidianNotesExportService.writeVaultZipArchive(payloads: payloads, options: options)
            statusMessage = "已打包 \(payloads.count) 份独立 Markdown 为 ZIP"
        } catch {
            statusMessage = "打包失败：\(error.localizedDescription)"
        }
    }
}
