import Foundation
import SwiftData

struct TXTChapterConfiguration: Codable, Equatable, Sendable {
    let rule: TXTChapterRule
    /// Also invalidates in-flight reader loads when the same rule is applied again.
    let revision: UUID
}

struct TXTRepairRecord: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable { case progress, bookmark, paragraphNote, chapterReview }
    let id: String
    let kind: Kind
    let recordID: UUID?
    let chapterIndex: Int
    let chapterTitle: String
    let offset: Int
    let positionKind: BookmarkPositionKind?
    let excerpt: String
    let note: String
    let color: String
    let createdAt: Date?
}

struct TXTRepairCandidate: Identifiable {
    var id: TXTSourceAnchor { anchor }
    let label: String
    let anchor: TXTSourceAnchor
}

struct TXTRepairIssue: Identifiable {
    var id: String { record.id }
    let record: TXTRepairRecord
    let reason: String
    let candidates: [TXTRepairCandidate]
}

struct TXTRepairSnapshot: Equatable, Sendable {
    let bookID: UUID
    let title: String
    let configuration: Data?
    let chapterIDs: [UUID]
    let chapters: [ChapterMeta]
    let records: [TXTRepairRecord]
    let rules: [ReplaceRuleSnapshot]
    let scriptMode: ChineseScriptMode
    let typography: ReaderTypographyConfig
    let showComments: Bool

    @MainActor init(book: Book, context: ModelContext, settings: ReaderSettingsStore) throws {
        bookID = book.id
        title = book.title
        configuration = book.txtChapterConfigurationData
        let sorted = book.sortedChapters
        chapterIDs = sorted.map { $0.id }
        chapters = sorted.map { ChapterMeta(index: $0.index, title: $0.title, byteOffset: $0.byteOffset, byteLength: $0.byteLength) }
        var collected = [TXTRepairRecord(id: "progress", kind: .progress, recordID: nil,
            chapterIndex: book.currentChapterIndex, chapterTitle: sorted.first(where: { $0.index == book.currentChapterIndex })?.title ?? "原阅读位置",
            offset: book.currentCharOffset, positionKind: .textUTF16, excerpt: "", note: "阅读进度", color: "", createdAt: nil)]
        collected += book.bookmarks.sorted { $0.id.uuidString < $1.id.uuidString }.map {
            TXTRepairRecord(id: "bookmark:" + $0.id.uuidString, kind: .bookmark, recordID: $0.id,
                chapterIndex: $0.chapterIndex, chapterTitle: $0.chapterTitle, offset: $0.charOffset,
                positionKind: $0.positionKind, excerpt: $0.excerpt, note: $0.note, color: "", createdAt: $0.createdAt)
        }
        let id = book.id
        let notes = try context.fetch(FetchDescriptor<LocalReaderNote>(predicate: #Predicate { $0.bookID == id }))
        collected += notes.sorted { $0.id.uuidString < $1.id.uuidString }.map {
            TXTRepairRecord(id: "note:" + $0.id.uuidString, kind: $0.paragraphIndex < 0 ? .chapterReview : .paragraphNote,
                recordID: $0.id, chapterIndex: $0.chapterIndex, chapterTitle: $0.chapterTitle,
                offset: $0.paragraphIndex, positionKind: .textUTF16, excerpt: $0.paragraphExcerpt,
                note: $0.content, color: $0.highlightColorHex, createdAt: $0.createdAt)
        }
        records = collected
        rules = settings.replaceRulesEnabled(for: book.id)
            ? try context.fetch(FetchDescriptor<ReplaceRule>(predicate: #Predicate { $0.isEnabled })).map { $0.snapshot }
            : []
        scriptMode = settings.chineseScriptMode(for: book.id)
        typography = settings.typographyConfig(forBookID: book.id, bookTitle: book.title)
        showComments = settings.showInlineComments
    }
}

/// Builds `TXTSourceMap` lazily per chapter so repairing an 80 MB / 5,000-chapter TXT only maps touched chapters.
final class TXTSourceMapCache: @unchecked Sendable {
    private let lock = NSLock()
    private let data: Data
    private let chaptersByIndex: [Int: ChapterMeta]
    private let rules: [ReplaceRuleSnapshot]
    private let bookTitle: String
    private let scriptMode: ChineseScriptMode
    private var cache: [Int: TXTSourceMap] = [:]

    init(data: Data, chapters: [ChapterMeta], rules: [ReplaceRuleSnapshot], bookTitle: String, scriptMode: ChineseScriptMode) {
        self.data = data
        self.chaptersByIndex = Dictionary(uniqueKeysWithValues: chapters.map { ($0.index, $0) })
        self.rules = rules
        self.bookTitle = bookTitle
        self.scriptMode = scriptMode
    }

    subscript(_ index: Int) -> TXTSourceMap? {
        lock.withLock {
            if let hit = cache[index] { return hit }
            guard let chapter = chaptersByIndex[index],
                  let built = try? TXTSourceMap(data: data, chapter: chapter, rules: rules, bookTitle: bookTitle, scriptMode: scriptMode) else {
                return nil
            }
            cache[index] = built
            return built
        }
    }
}

struct TXTRepairPreview {
    typealias Destination = (chapter: ChapterMeta, paragraph: Int, offset: Int, anchor: TXTSourceAnchor)
    let snapshot: TXTRepairSnapshot
    let data: Data
    let rule: TXTChapterRule
    let chapters: [ChapterMeta]
    let issues: [TXTRepairIssue]
    let sourceMaps: TXTSourceMapCache
    private(set) var resolutions: [String: TXTSourceAnchor]

    var records: [TXTRepairRecord] { snapshot.records }
    var canApply: Bool { unresolvedCount == 0 }
    var unresolvedCount: Int { records.filter { destination($0) == nil }.count }

    mutating func resolve(_ id: String, with anchor: TXTSourceAnchor) {
        guard let record = records.first(where: { $0.id == id }), destination(record, anchor: anchor) != nil else { return }
        resolutions[id] = anchor
    }

    func chapter(containing byte: Int) -> ChapterMeta? {
        guard byte >= 0, byte <= data.count else { return nil }
        return chapters.last { Int($0.byteOffset) <= byte }
    }

    private func chapter(for anchor: TXTSourceAnchor) -> ChapterMeta? {
        if let index = anchor.confirmedChapter { return chapters.first { $0.index == index } }
        return chapter(containing: anchor.absoluteUTF8)
    }

    func resolvedChapter(for record: TXTRepairRecord) -> ChapterMeta? {
        destination(record)?.chapter
    }

    func manualCandidates(chapterIndex: Int, positionKind: BookmarkPositionKind) -> [TXTRepairCandidate] {
        guard let map = sourceMaps[chapterIndex] else { return [] }
        return map.paragraphs.enumerated().map { index, paragraph in
            return TXTRepairCandidate(label: "第 \(index + 1) 段 · \(paragraph.text)",
                anchor: TXTSourceAnchor(absoluteUTF8: paragraph.absoluteUTF8 ?? Int(map.chapter.byteOffset), positionKind: positionKind,
                    confirmedChapter: chapterIndex, confirmedParagraph: index))
        }
    }

    /// Rebuild bubbles after all note resolutions, before converting source anchors
    /// back into the reader's rendered UTF-16 offsets.
    func renderedChapter(_ index: Int) -> NSAttributedString? {
        guard let map = sourceMaps[index] else { return nil }
        let noteRecords = records.filter { $0.kind == .paragraphNote || $0.kind == .chapterReview }
        var counts: [Int: Int] = [:]
        for record in noteRecords {
            guard let anchor = resolutions[record.id], chapter(for: anchor)?.index == index else { continue }
            let paragraph = record.kind == .chapterReview ? -1 : map.position(for: anchor)?.paragraphIndex
            if let paragraph { counts[paragraph, default: 0] += 1 }
        }
        return Self.render(map, counts: counts, snapshot: snapshot)
    }

    static func render(_ map: TXTSourceMap, counts: [Int: Int], snapshot: TXTRepairSnapshot) -> NSAttributedString {
        let anchors = counts.sorted { $0.key < $1.key }.map { paragraph, count in
            CommentAnchor(id: "local-\(paragraph)", paragraphIndex: paragraph, kind: paragraph < 0 ? .chapter : .paragraph,
                count: count, title: paragraph < 0 ? "本章说" : "段评批注")
        }
        return TextPaginator.buildAttributedChapter(title: snapshot.scriptMode.convert(map.chapter.title), content: map.text,
            config: snapshot.typography, comments: ChapterCommentsBundle(anchors: anchors), showComments: snapshot.showComments)
    }

    func destination(_ record: TXTRepairRecord, renderedText: NSAttributedString? = nil) -> Destination? {
        guard let anchor = resolutions[record.id] else { return nil }
        return destination(record, anchor: anchor, renderedText: renderedText)
    }

    fileprivate func destination(_ record: TXTRepairRecord, anchor: TXTSourceAnchor, renderedText: NSAttributedString? = nil) -> Destination? {
        guard anchor.positionKind != .audioSeconds,
              record.kind == .bookmark || anchor.positionKind == .textUTF16,
              let chapter = chapter(for: anchor), let map = sourceMaps[chapter.index] else { return nil }
        if record.kind == .chapterReview { return (chapter, -1, 0, anchor) }
        let atTitle = anchor.confirmedChapter == nil && anchor.confirmedParagraph == nil && anchor.absoluteUTF8 == Int(chapter.byteOffset)
        if atTitle, record.kind != .paragraphNote { return (chapter, 0, 0, anchor) }
        guard let position = map.position(for: anchor) else { return nil }
        let offset: Int
        if anchor.positionKind == .ttsParagraph {
            offset = position.paragraphIndex + 1
        } else if let rendered = renderedText ?? renderedChapter(chapter.index) {
            if let renderedOffset = ChapterBodyText.renderedOffset(for: position, in: rendered) { offset = renderedOffset }
            else {
                guard position.localUTF16Offset == map.paragraphs[position.paragraphIndex].range.length else { return nil }
                var end: Int?
                rendered.enumerateAttributes(in: NSRange(location: 0, length: rendered.length)) { attributes, range, _ in
                    if attributes[.novelParagraphIndex] as? Int == position.paragraphIndex,
                       attributes[.novelChapterTitleLine] == nil, attributes[.novelCommentAnchorID] == nil,
                       attributes[.novelCommentBubbleKind] == nil { end = NSMaxRange(range) }
                }
                guard let end else { return nil }
                offset = end
            }
        } else { return nil }
        return (chapter, position.paragraphIndex, offset, anchor)
    }
}

enum TXTTOCRepair {
    @MainActor static func preview(book: Book, context: ModelContext, settings: ReaderSettingsStore,
                                   rule: TXTChapterRule, storageRoot: URL? = nil) async throws -> TXTRepairPreview {
        guard book.sourceType == .localTXT else { throw TXTRepairError.invalidDirectory }
        let snapshot = try TXTRepairSnapshot(book: book, context: context, settings: settings)
        let url = LocalFileStorage.normalizedTXTURL(for: book.id, root: storageRoot)
        let cancellation = TXTScanCancellation()
        let task = Task.detached(priority: .userInitiated) {
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) else { throw TXTRepairError.invalidDirectory }
            let chapters = try TXTChapterScanner.scan(text, rule: rule, cancellation: cancellation, timeout: deadline - ProcessInfo.processInfo.systemUptime)
            var oldMaps: [Int: TXTSourceMap] = [:]
            for index in Set(snapshot.records.map { $0.chapterIndex }) {
                if let meta = snapshot.chapters.first(where: { $0.index == index }) {
                    oldMaps[index] = try TXTSourceMap(data: data, chapter: meta, rules: snapshot.rules, bookTitle: snapshot.title,
                        scriptMode: snapshot.scriptMode, cancellation: cancellation, deadline: deadline)
                }
            }
            let maps = TXTSourceMapCache(data: data, chapters: chapters, rules: snapshot.rules, bookTitle: snapshot.title, scriptMode: snapshot.scriptMode)
            return (data, chapters, maps, oldMaps)
        }
        let (data, chapters, maps, oldMaps) = try await withTaskCancellationHandler { try await task.value } onCancel: { cancellation.cancel(); task.cancel() }
        try Task.checkCancellation()
        var preview = TXTRepairPreview(snapshot: snapshot, data: data, rule: rule, chapters: chapters, issues: [], sourceMaps: maps, resolutions: [:])
        var issues: [TXTRepairIssue] = []
        var oldRendered: [Int: NSAttributedString] = [:]
        for record in snapshot.records {
            let map = oldMaps[record.chapterIndex]
            var candidates: [TXTRepairCandidate] = []
            func add(_ anchor: TXTSourceAnchor?, label: String) {
                guard let anchor, !candidates.contains(where: { $0.anchor == anchor }) else { return }
                candidates.append(TXTRepairCandidate(label: label, anchor: anchor))
            }
            if let map {
                if record.kind == .chapterReview {
                    add(TXTSourceAnchor(absoluteUTF8: Int(map.chapter.byteOffset), positionKind: .textUTF16), label: "原章起始位置")
                } else if record.kind == .paragraphNote {
                    let index = record.offset
                    if map.paragraphs.indices.contains(index), record.excerpt.isEmpty || map.paragraphs[index].text.contains(record.excerpt) || record.excerpt.contains(map.paragraphs[index].text) {
                        add(map.anchor(paragraphIndex: index, kind: .textUTF16), label: "原段落第 \(index + 1) 段")
                    } else {
                        for (index, paragraph) in map.paragraphs.enumerated() where !record.excerpt.isEmpty && (paragraph.text.contains(record.excerpt) || record.excerpt.contains(paragraph.text)) {
                            add(map.anchor(paragraphIndex: index, kind: .textUTF16), label: "原章第 \(index + 1) 段 · \(paragraph.text)")
                        }
                    }
                } else {
                    if record.positionKind == .ttsParagraph || record.positionKind == nil {
                        add(map.anchor(paragraphIndex: record.offset, kind: .ttsParagraph), label: "确认为朗读段落：\(record.offset + 1)")
                    }
                    if record.positionKind == .textUTF16 || record.positionKind == nil {
                        if oldRendered[record.chapterIndex] == nil {
                            var counts: [Int: Int] = [:]
                            for note in snapshot.records where (note.kind == .paragraphNote || note.kind == .chapterReview) && note.chapterIndex == record.chapterIndex { counts[note.kind == .chapterReview ? -1 : note.offset, default: 0] += 1 }
                            oldRendered[record.chapterIndex] = TXTRepairPreview.render(map, counts: counts, snapshot: snapshot)
                        }
                        let rendered = oldRendered[record.chapterIndex]!
                        add(sourceAnchor(renderedOffset: record.offset, rendered: rendered, map: map), label: "确认为正文位置：\(record.offset)")
                    }
                }
            }
            let validCandidates = candidates.filter { preview.destination(record, anchor: $0.anchor) != nil }
            if candidates.count == 1, validCandidates.count == 1, record.kind != .bookmark || record.positionKind != nil {
                preview.resolve(record.id, with: validCandidates[0].anchor)
            } else {
                let reason: String
                if record.positionKind == nil { reason = "旧书签没有位置类型，请确认正文位置或朗读段落。" }
                else if !candidates.isEmpty && validCandidates.isEmpty { reason = "新目录中原位置的正文已被净化替换、移除或无法转换，请手动选择新章节与段落。" }
                else { reason = "原位置无法唯一定位，请选择新目录中的段落。" }
                issues.append(TXTRepairIssue(record: record, reason: reason, candidates: validCandidates))
            }
        }
        return TXTRepairPreview(snapshot: snapshot, data: data, rule: rule, chapters: chapters, issues: issues, sourceMaps: maps, resolutions: preview.resolutions)
    }

    private static func sourceAnchor(renderedOffset: Int, rendered: NSAttributedString, map: TXTSourceMap) -> TXTSourceAnchor? {
        guard renderedOffset >= 0, renderedOffset <= rendered.length else { return nil }
        if renderedOffset == 0 { return TXTSourceAnchor(absoluteUTF8: Int(map.chapter.byteOffset), positionKind: .textUTF16) }
        if renderedOffset < rendered.length, rendered.attribute(.novelChapterTitleLine, at: renderedOffset, effectiveRange: nil) != nil {
            return TXTSourceAnchor(absoluteUTF8: Int(map.chapter.byteOffset), positionKind: .textUTF16)
        }
        var offsets: [Int: Int] = [:]
        var closest: TXTSourceAnchor?
        var visitedBody = false
        var hitBody = false
        rendered.enumerateAttributes(in: NSRange(location: 0, length: rendered.length)) { attributes, range, stop in
            guard let paragraph = attributes[.novelParagraphIndex] as? Int, map.paragraphs.indices.contains(paragraph),
                  attributes[.novelChapterTitleLine] == nil, attributes[.novelCommentAnchorID] == nil, attributes[.novelCommentBubbleKind] == nil else { return }
            if !visitedBody, renderedOffset < range.location {
                closest = TXTSourceAnchor(absoluteUTF8: Int(map.chapter.byteOffset), positionKind: .textUTF16)
                stop.pointee = true
                return
            }
            visitedBody = true
            let consumed = offsets[paragraph, default: 0]
            let local = min(map.paragraphs[paragraph].range.length, consumed + max(0, min(range.length, renderedOffset - range.location)))
            let anchor = map.anchor(bodyUTF16Offset: map.paragraphs[paragraph].range.location + local)
            offsets[paragraph] = consumed + range.length
            if renderedOffset < NSMaxRange(range) { closest = anchor; hitBody = true; stop.pointee = true }
            else { closest = anchor }
        }
        if hitBody { return closest }
        return closest
    }

    @MainActor static func apply(_ preview: TXTRepairPreview, to book: Book, context: ModelContext, settings: ReaderSettingsStore,
                                player: TTSPlayer? = nil, storageRoot: URL? = nil, save: (ModelContext) throws -> Void = { try $0.save() }) throws {
        guard preview.canApply else { throw TXTRepairError.unresolved }
        let file = LocalFileStorage.normalizedTXTURL(for: book.id, root: storageRoot)
        guard book.sourceType == .localTXT,
              try TXTRepairSnapshot(book: book, context: context, settings: settings) == preview.snapshot,
              try Data(contentsOf: file) == preview.data else { throw TXTRepairError.stalePreview }
        var rendered: [Int: NSAttributedString] = [:]
        let destinations = try preview.records.map { record in
            if let chapter = preview.resolvedChapter(for: record), rendered[chapter.index] == nil {
                rendered[chapter.index] = preview.renderedChapter(chapter.index)
            }
            guard let destination = preview.destination(record, renderedText: preview.resolvedChapter(for: record).flatMap { rendered[$0.index] }) else { throw TXTRepairError.unresolved }
            return (record, destination)
        }
        // Save unrelated pending changes before opening this single-save rollback boundary.
        try context.save()
        if player?.activeBook?.id == book.id { player?.stop() }
        TXTReaderInvalidation.prepare(bookID: book.id)
        defer { TXTReaderInvalidation.reload(bookID: book.id) }
        let autosave = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = autosave }
        let oldChapters = book.chapters
        let oldChapterSnapshots = book.sortedChapters.map { ch in
            (
                id: ch.id,
                index: ch.index,
                title: ch.title,
                url: ch.url,
                byteOffset: ch.byteOffset,
                byteLength: ch.byteLength,
                cachedContent: ch.cachedContent,
                cachedCommentsJSON: ch.cachedCommentsJSON
            )
        }
        let oldChapterIDs = oldChapterSnapshots.map(\.id)
        let oldTotalChapters = book.totalChapters
        let oldConfigData = book.txtChapterConfigurationData
        let oldChapterIndex = book.currentChapterIndex
        let oldCharOffset = book.currentCharOffset
        let oldBookmarkStates = book.bookmarks.map { ($0, $0.chapterIndex, $0.chapterTitle, $0.charOffset, $0.positionKind) }
        var replacement: [Chapter] = []
        var oldNoteStates: [(LocalReaderNote, Int, String, Int)] = []
        do {
            // Fetch notes BEFORE mutating SwiftData models: in iOS 26 SwiftData, `context.fetch`
            // can implicitly persist pending changes even with `autosaveEnabled = false`, which
            // would defeat `context.rollback()` if `save(context)` fails later.
            let bookID = book.id
            let notes = try context.fetch(FetchDescriptor<LocalReaderNote>(predicate: #Predicate { $0.bookID == bookID }))
            oldNoteStates = notes.map { ($0, $0.chapterIndex, $0.chapterTitle, $0.paragraphIndex) }
            replacement = preview.chapters.map { Chapter(index: $0.index, title: $0.title, byteOffset: $0.byteOffset, byteLength: $0.byteLength, book: book) }
            replacement.forEach { context.insert($0) }
            book.chapters = replacement
            oldChapters.forEach { context.delete($0) }
            book.totalChapters = replacement.count
            book.txtChapterConfigurationData = try JSONEncoder().encode(TXTChapterConfiguration(rule: preview.rule, revision: UUID()))
            for (record, destination) in destinations {
                switch record.kind {
                case .progress:
                    book.currentChapterIndex = destination.chapter.index
                    book.currentCharOffset = destination.offset
                case .bookmark:
                    guard let bookmark = book.bookmarks.first(where: { $0.id == record.recordID }) else { throw TXTRepairError.stalePreview }
                    bookmark.chapterIndex = destination.chapter.index
                    bookmark.chapterTitle = destination.chapter.title
                    bookmark.charOffset = destination.offset
                    bookmark.positionKind = destination.anchor.positionKind
                case .paragraphNote, .chapterReview:
                    guard let note = notes.first(where: { $0.id == record.recordID }) else { throw TXTRepairError.stalePreview }
                    note.chapterIndex = destination.chapter.index
                    note.chapterTitle = destination.chapter.title
                    note.paragraphIndex = destination.paragraph
                }
            }
            try save(context)
        } catch {
            context.rollback()
            // On iOS 26 SwiftData, `ModelContext.rollback()` can fail to revert scalar and
            // relationship mutations on `@Attribute(.unique)` models (`Book`/`Chapter`) after
            // bulk child insert+delete. Explicitly restore the pre-apply snapshot if anything lingered.
            if book.totalChapters != oldTotalChapters
                || book.txtChapterConfigurationData != oldConfigData
                || book.currentChapterIndex != oldChapterIndex
                || book.currentCharOffset != oldCharOffset
                || book.sortedChapters.map(\.id) != oldChapterIDs {
                for ch in replacement where !ch.isDeleted {
                    context.delete(ch)
                }
                if oldChapters.allSatisfy({ !$0.isDeleted && $0.modelContext != nil }) {
                    book.chapters = oldChapters
                } else {
                    let restored = oldChapterSnapshots.map { snap -> Chapter in
                        let ch = Chapter(
                            id: snap.id,
                            index: snap.index,
                            title: snap.title,
                            url: snap.url,
                            byteOffset: snap.byteOffset,
                            byteLength: snap.byteLength,
                            cachedContent: snap.cachedContent,
                            book: book
                        )
                        ch.cachedCommentsJSON = snap.cachedCommentsJSON
                        context.insert(ch)
                        return ch
                    }
                    book.chapters = restored
                }
                book.totalChapters = oldTotalChapters
                book.txtChapterConfigurationData = oldConfigData
                book.currentChapterIndex = oldChapterIndex
                book.currentCharOffset = oldCharOffset
                for (bm, ci, ct, off, pk) in oldBookmarkStates {
                    bm.chapterIndex = ci
                    bm.chapterTitle = ct
                    bm.charOffset = off
                    bm.positionKind = pk
                }
                for (note, ci, ct, pi) in oldNoteStates {
                    note.chapterIndex = ci
                    note.chapterTitle = ct
                    note.paragraphIndex = pi
                }
            }
            throw error
        }
    }
}

/// Weak registration keeps cancellation scoped to this book, including a reader
/// that is waiting for a provider that ignores Task cancellation.
@MainActor enum TXTReaderInvalidation {
    @MainActor private final class Entry {
        weak var reader: ReaderViewModel?
        let bookID: UUID
        init(_ reader: ReaderViewModel) { self.reader = reader; bookID = reader.book.id }
    }
    private static var entries: [Entry] = []
    static func register(_ reader: ReaderViewModel) { entries.removeAll { $0.reader == nil }; entries.append(Entry(reader)) }
    static func prepare(bookID: UUID) { for entry in entries where entry.bookID == bookID { entry.reader?.invalidateTXTDirectory() } }
    static func reload(bookID: UUID) {
        for entry in entries where entry.bookID == bookID {
            Task { [weak reader = entry.reader] in await reader?.reloadTXTDirectory() }
        }
    }
}
