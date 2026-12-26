import SwiftData
import SwiftUI

struct PendingTXTRecoveryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var scheme
    @Environment(ThemeManager.self) private var themes
    @Query(sort: \PendingTXTRecovery.createdAt, order: .reverse) private var pending: [PendingTXTRecovery]
    @State private var message: String?
    @State private var decodedPayloads: [String: PendingTXTRecoveryPayload] = [:]
    private var palette: AppSkinPalette { themes.resolvedPalette(colorScheme: scheme) }
    private var pendingSignature: String {
        pending.map { "\($0.key):\($0.payloadData.count)" }.joined(separator: "|")
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                StudyPageHeader(subtitle: "WebDAV · TXT 目录身份核对", title: "待恢复定位", palette: palette)
                if pending.isEmpty {
                    Text("暂无待恢复的 TXT 定位记录。")
                        .foregroundStyle(palette.inkSecondary).padding(18).studyCard(palette)
                }
                if let message { Text(message).foregroundStyle(palette.accent).padding(18).studyCard(palette) }
                ForEach(pending, id: \.key) { record in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(record.bookTitle).font(.bookSerif(size: 20, weight: .semibold))
                        Text(record.reason).font(.subheadline).foregroundStyle(palette.inkSecondary)
                        if let payload = decodedPayloads[record.key] {
                            Text("原进度：第 \(payload.book.currentChapterIndex + 1) 章 · 位置 \(payload.book.currentCharOffset)")
                                .font(.caption.monospacedDigit())
                            ForEach(Array(payload.book.bookmarks.enumerated()), id: \.offset) { _, mark in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(mark.chapterTitle).font(.bookSerif(size: 16, weight: .medium))
                                    Text(mark.excerpt)
                                    if !mark.note.isEmpty { Text(mark.note).font(.caption) }
                                    Text(mark.positionKindRaw.flatMap(BookmarkPositionKind.init(rawValue:))?.label ?? "旧记录 · 未知位置类型")
                                        .font(.caption).foregroundStyle(palette.inkMuted)
                                }
                            }
                            ForEach(payload.notes, id: \.id) { note in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(note.chapterTitle).font(.bookSerif(size: 16, weight: .medium))
                                    Text(note.paragraphExcerpt)
                                    Text(note.content).font(.subheadline)
                                    if !note.highlightColorHex.isEmpty { Text("已保留原划线颜色与创建时间").font(.caption).foregroundStyle(palette.inkMuted) }
                                }
                            }
                            if payload.book.txtDirectoryIdentity != nil {
                                Button("核对目录并恢复") { retry(record, payload) }
                                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                            } else {
                                Text("这份旧备份缺少目录身份，已保留全部记录。请根据上方原章节与摘录在正文中核对位置。")
                                    .font(.caption).foregroundStyle(palette.inkSecondary)
                            }
                        }
                    }.padding(18).studyCard(palette)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
        }
        .foregroundStyle(palette.inkPrimary).tint(palette.accent).studyCanvas(palette)
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .task(id: pendingSignature) {
            let items = pending.map { ($0.key, $0.payloadData) }
            let decoded = await Task.detached(priority: .userInitiated) {
                var map: [String: PendingTXTRecoveryPayload] = [:]
                let decoder = JSONDecoder()
                for (key, data) in items {
                    if let payload = try? decoder.decode(PendingTXTRecoveryPayload.self, from: data) {
                        map[key] = payload
                    }
                }
                return map
            }.value
            decodedPayloads = decoded
        }
    }

    private func retry(_ record: PendingTXTRecovery, _ payload: PendingTXTRecoveryPayload) {
        do {
            let books = try context.fetch(FetchDescriptor<Book>())
            guard let book = WebDAVSyncService.matchingRestoreBook(payload.book, in: books),
                  payload.book.txtDirectoryIdentity?.rule == (payload.book.txtChapterConfiguration?.rule ?? .automatic),
                  TXTDirectoryIdentity.current(for: book) == payload.book.txtDirectoryIdentity else {
                message = "当前原文件或目录仍不同，请先导入正确原文件并使用相同分章规则。待恢复记录已保留。"
                return
            }
            let summary = try WebDAVSyncService.mergeRestore(NovelReaderBackupPayload(schemaVersion: 4, exportedAt: .now,
                books: [payload.book], bookSources: [], replaceRules: [], notes: payload.notes), into: context, themeManager: themes)
            guard summary.localBooksRequiringImport.isEmpty else { throw TXTRepairError.invalidDirectory }
            context.delete(record)
            try context.save()
            message = "目录身份一致，已恢复定位。"
        } catch { context.rollback(); message = error.localizedDescription }
    }
}
