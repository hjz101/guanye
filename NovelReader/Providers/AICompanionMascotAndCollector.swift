import Foundation
import Observation
import SwiftData
import SwiftUI
import UIKit

// MARK: - Cartoon Mascot Presets & Store

enum AICompanionMascotPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case inkFox
    case pageOwl
    case bambooSprite
    case starlightSprite

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .inkFox: return "墨团小狐"
        case .pageOwl: return "书页猫头鹰"
        case .bambooSprite: return "青竹书灵"
        case .starlightSprite: return "星羽小团"
        }
    }

    var tagline: String {
        switch self {
        case .inkFox: return "抱卷灵狐 · 清朗书房"
        case .pageOwl: return "博学枭枭 · 考据助手"
        case .bambooSprite: return "翠竹书灵 · 治愈伴读"
        case .starlightSprite: return "星夜毛团 · 深夜暖伴"
        }
    }

    var assetName: String {
        switch self {
        case .inkFox: return "AIMascotInkFox"
        case .pageOwl: return "AIMascotPageOwl"
        case .bambooSprite: return "AIMascotBambooSprite"
        case .starlightSprite: return "AIMascotStarlightSprite"
        }
    }
}

struct AIMascotBackupDTO: Codable, Sendable, Equatable {
    var selectedPresetRaw: String
    var useCustomImage: Bool
    var showInReader: Bool
    var autoCollectEnabled: Bool = false
    var autoCollectChapterInterval: Int = 5
    var customImageBase64: String? = nil
}

@Observable
@MainActor
final class AICompanionMascotStore {
    static let shared = AICompanionMascotStore()

    private enum Keys {
        static let selectedPreset = "ai.mascot.selectedPreset.v1"
        static let useCustomImage = "ai.mascot.useCustomImage.v1"
        static let showInReader = "ai.mascot.showInReader.v1"
        static let autoCollectEnabled = "ai.mascot.autoCollectEnabled.v1"
        static let autoCollectChapterInterval = "ai.mascot.autoCollectChapterInterval.v1"
    }

    private let defaults: UserDefaults
    private let customImageURL: URL

    var selectedPreset: AICompanionMascotPreset {
        didSet { defaults.set(selectedPreset.rawValue, forKey: Keys.selectedPreset) }
    }

    var useCustomImage: Bool {
        didSet { defaults.set(useCustomImage, forKey: Keys.useCustomImage) }
    }

    var showInReader: Bool {
        didSet { defaults.set(showInReader, forKey: Keys.showInReader) }
    }

    /// Opt-in background silent auto-collection after reading `autoCollectChapterInterval` genuine chapters (off by default).
    var autoCollectEnabled: Bool {
        didSet { defaults.set(autoCollectEnabled, forKey: Keys.autoCollectEnabled) }
    }

    var autoCollectChapterInterval: Int {
        didSet { defaults.set(max(2, min(20, autoCollectChapterInterval)), forKey: Keys.autoCollectChapterInterval) }
    }

    private(set) var customImage: UIImage?
    private(set) var imageRevision: UInt64 = 0

    init(defaults: UserDefaults = .standard, storageDirectory: URL? = nil) {
        self.defaults = defaults
        let dir: URL
        if let storageDirectory {
            dir = storageDirectory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            dir = base.appendingPathComponent("NovelReader/AIMascot", isDirectory: true)
        }
        self.customImageURL = dir.appendingPathComponent("custom_mascot.png")
        let savedPreset = defaults.string(forKey: Keys.selectedPreset)
            .flatMap(AICompanionMascotPreset.init(rawValue:)) ?? .inkFox
        self.selectedPreset = savedPreset
        self.useCustomImage = defaults.bool(forKey: Keys.useCustomImage)
        if defaults.object(forKey: Keys.showInReader) == nil {
            self.showInReader = true
        } else {
            self.showInReader = defaults.bool(forKey: Keys.showInReader)
        }
        self.autoCollectEnabled = defaults.bool(forKey: Keys.autoCollectEnabled)
        let savedInterval = defaults.integer(forKey: Keys.autoCollectChapterInterval)
        self.autoCollectChapterInterval = savedInterval >= 2 ? savedInterval : 5
        loadCustomImage()
    }

    func exportBackupSnapshot() -> AIMascotBackupDTO {
        let customBase64: String? = {
            guard let data = try? Data(contentsOf: customImageURL), data.count <= 512 * 1024 else { return nil }
            return data.base64EncodedString()
        }()
        return AIMascotBackupDTO(
            selectedPresetRaw: selectedPreset.rawValue,
            useCustomImage: useCustomImage,
            showInReader: showInReader,
            autoCollectEnabled: autoCollectEnabled,
            autoCollectChapterInterval: autoCollectChapterInterval,
            customImageBase64: customBase64
        )
    }

    func restoreFromBackup(_ dto: AIMascotBackupDTO) {
        if let preset = AICompanionMascotPreset(rawValue: dto.selectedPresetRaw) {
            selectedPreset = preset
        }
        showInReader = dto.showInReader
        autoCollectEnabled = dto.autoCollectEnabled
        autoCollectChapterInterval = max(2, min(20, dto.autoCollectChapterInterval))
        if let b64 = dto.customImageBase64, let data = Data(base64Encoded: b64) {
            _ = saveCustomImageData(data)
            useCustomImage = dto.useCustomImage
        } else {
            useCustomImage = dto.useCustomImage && customImage != nil
        }
    }

    var hasCustomImage: Bool { customImage != nil }

    var activeDisplayName: String {
        if useCustomImage && customImage != nil { return "自定义形象" }
        return selectedPreset.displayName
    }

    /// Saves a user-picked photo resized to <= 256px square PNG so the floating orb stays crisp & low-memory.
    @discardableResult
    func saveCustomImageData(_ data: Data) -> Bool {
        guard let source = UIImage(data: data),
              let resized = Self.normalizedSquareAvatar(source, maxDimension: 256),
              let pngData = resized.pngData() else {
            return false
        }
        do {
            try FileManager.default.createDirectory(
                at: customImageURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try pngData.write(to: customImageURL, options: [.atomic])
            customImage = resized
            useCustomImage = true
            imageRevision &+= 1
            return true
        } catch {
            AppDiagnosticLog.shared.warn(.reader, "保存自定义伴读形象失败：\(error.localizedDescription)")
            return false
        }
    }

    func removeCustomImage() {
        try? FileManager.default.removeItem(at: customImageURL)
        customImage = nil
        useCustomImage = false
        imageRevision &+= 1
    }

    func selectPreset(_ preset: AICompanionMascotPreset) {
        selectedPreset = preset
        useCustomImage = false
        imageRevision &+= 1
    }

    private func loadCustomImage() {
        guard let data = try? Data(contentsOf: customImageURL),
              let img = UIImage(data: data) else {
            customImage = nil
            return
        }
        customImage = img
    }

    private nonisolated static func normalizedSquareAvatar(_ image: UIImage, maxDimension: CGFloat) -> UIImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

// MARK: - Unified Batch Extraction Result & Parser

/// Structured 4-in-1 extraction payload parsed from a single AI batch response.
struct AICompanionBatchExtractionResult: Equatable, Sendable {
    var characters: [AICharacterDraft] = []
    var clues: [AIForeshadowingDraft] = []
    var worldbuilding: [AIWorldbuildingDraft] = []
    var summary: String = ""

    var isEmpty: Bool {
        characters.isEmpty && clues.isEmpty && worldbuilding.isEmpty && summary.isEmpty
    }

    private enum ParseSection { case none, characters, clues, worldbuilding, summary }

    /// Tolerant multi-section parser supporting `[人物]`, `【人物】`, `## 人物`, etc.
    nonisolated static func parse(_ raw: String) -> AICompanionBatchExtractionResult {
        var current: ParseSection = .none
        var charLines: [String] = []
        var clueLines: [String] = []
        var codexLines: [String] = []
        var summaryLines: [String] = []

        for rawLine in raw.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if let detected = detectSectionHeader(trimmed) {
                current = detected
                continue
            }
            if isNoContentMarker(trimmed) { continue }
            switch current {
            case .characters: charLines.append(trimmed)
            case .clues: clueLines.append(trimmed)
            case .worldbuilding: codexLines.append(trimmed)
            case .summary: summaryLines.append(trimmed)
            case .none: break
            }
        }

        let summaryText = summaryLines
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return AICompanionBatchExtractionResult(
            characters: AICharacterDraft.parse(charLines.joined(separator: "\n")),
            clues: AIForeshadowingDraft.parse(clueLines.joined(separator: "\n")),
            worldbuilding: AIWorldbuildingDraft.parse(codexLines.joined(separator: "\n")),
            summary: String(summaryText.prefix(900))
        )
    }

    private nonisolated static func detectSectionHeader(_ line: String) -> ParseSection? {
        let stripped = line
            .trimmingCharacters(in: CharacterSet(charactersIn: "#*[]【】()（）:： "))
            .replacingOccurrences(of: " ", with: "")
        guard stripped.count <= 14 else { return nil }
        if stripped.contains("人物") && !line.contains("｜") && !line.contains("|") {
            return .characters
        }
        if (stripped.contains("伏笔") || stripped.contains("线索")) && !line.contains("｜") && !line.contains("|") {
            return .clues
        }
        if (stripped.contains("设定") || stripped.contains("世界观") || stripped.contains("词条")) && !line.contains("｜") && !line.contains("|") {
            return .worldbuilding
        }
        if (stripped.contains("摘要") || stripped.contains("剧情") || stripped.contains("总结")) && !line.contains("｜") && !line.contains("|") {
            return .summary
        }
        return nil
    }

    private nonisolated static func isNoContentMarker(_ line: String) -> Bool {
        let cleaned = line
            .trimmingCharacters(in: CharacterSet(charactersIn: "-*•·（）() "))
        return cleaned == "无" || cleaned == "暂无" || cleaned == "无新增" || cleaned == "无新内容" || cleaned == "无明显伏笔"
    }
}

// MARK: - Full-Span Incremental Auto Collector

struct AICompanionCollectionBatch: Sendable {
    let startChapterIndex: Int
    let endChapterIndex: Int
    let chapters: [AIReadingContext.ChapterExcerpt]

    var rangeLabel: String {
        startChapterIndex == endChapterIndex
            ? "第\(startChapterIndex + 1)章"
            : "第\(startChapterIndex + 1)–\(endChapterIndex + 1)章"
    }
}

struct AICompanionBookCollectionStatus: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case collecting
        case completed
        case upToDate
        case failed
    }

    var phase: Phase = .idle
    var startChapterIndex: Int = 0
    var targetChapterIndex: Int = 0
    var completedBatchCount: Int = 0
    var totalBatchCount: Int = 0
    var currentBatchLabel: String = ""
    var addedCharacters: Int = 0
    var addedClues: Int = 0
    var addedCodex: Int = 0
    var addedDigests: Int = 0
    var message: String = ""
    var isSilent: Bool = false
    var updatedAt: Date = Date()

    var isRunning: Bool { phase == .collecting }

    var totalAddedCount: Int {
        addedCharacters + addedClues + addedCodex + addedDigests
    }

    var deltaTags: [String] {
        var tags: [String] = []
        if addedCharacters > 0 { tags.append("+\(addedCharacters) 人物") }
        if addedClues > 0 { tags.append("+\(addedClues) 伏笔") }
        if addedCodex > 0 { tags.append("+\(addedCodex) 设定") }
        if addedDigests > 0 { tags.append("+\(addedDigests) 摘要") }
        return tags
    }
}

/// Shared incremental collector invoked by both the in-reader floating cartoon mascot and the AI Companion Hub tab.
/// Collects EVERY chapter between the previous watermark and the target chapter by automatically batching so large spans never overflow model context.
@Observable
@MainActor
final class AICompanionAutoCollector {
    static let shared = AICompanionAutoCollector()

    nonisolated static let maxChaptersPerBatch = 6
    nonisolated static let maxCharsPerBatch = 11_000
    nonisolated static let maxCharsPerChapter = 2_400

    private let companionStore: AIReadingCompanionStore
    private let memoryStore: AICompanionMemoryStore
    private let codexStore: WorldbuildingCodexStore
    private let clueStore: ForeshadowingStore

    private(set) var statusByBook: [UUID: AICompanionBookCollectionStatus] = [:]
    private var activeTasks: [UUID: Task<Void, Never>] = [:]

    init(
        companionStore: AIReadingCompanionStore = .shared,
        memoryStore: AICompanionMemoryStore = .shared,
        codexStore: WorldbuildingCodexStore = .shared,
        clueStore: ForeshadowingStore = .shared
    ) {
        self.companionStore = companionStore
        self.memoryStore = memoryStore
        self.codexStore = codexStore
        self.clueStore = clueStore
    }

    func status(for bookID: UUID) -> AICompanionBookCollectionStatus {
        statusByBook[bookID] ?? AICompanionBookCollectionStatus()
    }

    func isCollecting(bookID: UUID) -> Bool {
        statusByBook[bookID]?.isRunning == true
    }

    func cancel(bookID: UUID) {
        activeTasks[bookID]?.cancel()
        activeTasks.removeValue(forKey: bookID)
        if var s = statusByBook[bookID], s.isRunning {
            s.phase = .idle
            s.message = "已取消收集"
            s.updatedAt = Date()
            statusByBook[bookID] = s
        }
        GuanyeLiveActivityManager.shared.end(kind: .aiCollect, finalSubtitle: "已取消收集")
    }

    func dismissFeedback(bookID: UUID) {
        guard let current = statusByBook[bookID], !current.isRunning else { return }
        statusByBook[bookID] = AICompanionBookCollectionStatus()
    }

    /// Splits a chapter span into context-safe batches while preserving every single chapter in order.
    nonisolated static func buildBatches(
        chapters: [AIReadingContext.ChapterExcerpt],
        maxChaptersPerBatch: Int = AICompanionAutoCollector.maxChaptersPerBatch,
        maxCharsPerBatch: Int = AICompanionAutoCollector.maxCharsPerBatch,
        maxCharsPerChapter: Int = AICompanionAutoCollector.maxCharsPerChapter
    ) -> [AICompanionCollectionBatch] {
        let ordered = chapters
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.index < $1.index }
        guard !ordered.isEmpty else { return [] }

        let chapterCap = max(1, maxChaptersPerBatch)
        let charCap = max(1_000, maxCharsPerBatch)

        var batches: [AICompanionCollectionBatch] = []
        var bucket: [AIReadingContext.ChapterExcerpt] = []
        var bucketChars = 0

        for chapter in ordered {
            let trimmedText = AIReadingContext.balancedTrim(chapter.text, maxChars: maxCharsPerChapter)
            let item = AIReadingContext.ChapterExcerpt(index: chapter.index, title: chapter.title, text: trimmedText)
            let cost = trimmedText.count + chapter.title.count + 8

            if !bucket.isEmpty && (bucket.count >= chapterCap || bucketChars + cost > charCap) {
                batches.append(
                    AICompanionCollectionBatch(
                        startChapterIndex: bucket.first!.index,
                        endChapterIndex: bucket.last!.index,
                        chapters: bucket
                    )
                )
                bucket = []
                bucketChars = 0
            }
            bucket.append(item)
            bucketChars += cost
        }
        if !bucket.isEmpty {
            batches.append(
                AICompanionCollectionBatch(
                    startChapterIndex: bucket.first!.index,
                    endChapterIndex: bucket.last!.index,
                    chapters: bucket
                )
            )
        }
        return batches
    }

    struct ReaderReadBoundaryOutcome: Equatable, Sendable {
        let chapters: [AIReadingContext.ChapterExcerpt]
        let isTargetPartiallyRead: Bool
        let watermarkCeiling: Int?
    }

    /// Enforces the active Reader's visible reading boundary (`currentChapterReadText != nil`) so full cached/disk text
    /// of `targetChapterIndex` never overrides the visible page/scroll boundary and partial chapters never advance
    /// the persistent collection watermark past `targetChapterIndex - 1`.
    nonisolated static func applyReaderReadBoundary(
        loadedChapters: [AIReadingContext.ChapterExcerpt],
        targetChapterIndex: Int,
        targetChapterTitle: String,
        currentChapterReadText: String?,
        pendingLowerBound: Int
    ) -> ReaderReadBoundaryOutcome {
        guard let rawCurrentRead = currentChapterReadText else {
            let ceiling = targetChapterIndex >= pendingLowerBound ? targetChapterIndex : nil
            return ReaderReadBoundaryOutcome(
                chapters: loadedChapters,
                isTargetPartiallyRead: false,
                watermarkCeiling: ceiling
            )
        }

        let trimmedRead = rawCurrentRead.trimmingCharacters(in: .whitespacesAndNewlines)
        let fullLoadedTarget = loadedChapters.first(where: { $0.index == targetChapterIndex })?.text
        let normalizedFullBaseline: String? = fullLoadedTarget.map { rawFull in
            let stripped = TextPaginator.stripDuplicateLeadingTitle(chapterTitle: targetChapterTitle, content: rawFull)
            let joined = ChapterBodyText.paragraphs(in: stripped).map(\.text).joined(separator: "\n")
            return joined.isEmpty ? rawFull.trimmingCharacters(in: .whitespacesAndNewlines) : joined
        }

        var adjusted = loadedChapters
        let isPartiallyRead: Bool
        if trimmedRead.isEmpty {
            adjusted.removeAll { $0.index == targetChapterIndex }
            isPartiallyRead = true
        } else {
            let excerpt = AIReadingContext.ChapterExcerpt(
                index: targetChapterIndex,
                title: targetChapterTitle,
                text: trimmedRead
            )
            if let existingIdx = adjusted.firstIndex(where: { $0.index == targetChapterIndex }) {
                adjusted[existingIdx] = excerpt
            } else {
                adjusted.append(excerpt)
                adjusted.sort { $0.index < $1.index }
            }
            if let baseline = normalizedFullBaseline, !baseline.isEmpty {
                isPartiallyRead = trimmedRead.count < baseline.count
            } else {
                isPartiallyRead = false
            }
        }

        let ceiling: Int?
        if isPartiallyRead {
            let candidate = targetChapterIndex - 1
            ceiling = (candidate >= pendingLowerBound && candidate >= 0) ? candidate : nil
        } else {
            ceiling = targetChapterIndex >= pendingLowerBound ? targetChapterIndex : nil
        }

        return ReaderReadBoundaryOutcome(
            chapters: adjusted,
            isTargetPartiallyRead: isPartiallyRead,
            watermarkCeiling: ceiling
        )
    }

    /// Collects all uncollected chapters from `(previousWatermark + 1)` through `throughChapterIndex` (inclusive).
    /// When already up to date, emits `.upToDate` unless `forceRecollectCurrent == true`.
    func collect(
        book: Book,
        throughChapterIndex: Int,
        currentChapterReadText: String? = nil,
        forceRecollectCurrent: Bool = false,
        silent: Bool = false,
        modelContext: ModelContext
    ) {
        let bookID = book.id
        if isCollecting(bookID: bookID) {
            return
        }

        let sortedChapters = book.sortedChapters
        let safeTarget = min(max(0, throughChapterIndex), max(0, sortedChapters.count - 1))
        guard !sortedChapters.isEmpty else {
            statusByBook[bookID] = AICompanionBookCollectionStatus(
                phase: .failed,
                message: "本书暂无可收集章节"
            )
            return
        }

        let pendingRange: ClosedRange<Int>
        if let uncovered = memoryStore.pendingCollectionRange(for: bookID, throughChapterIndex: safeTarget) {
            pendingRange = uncovered
        } else if forceRecollectCurrent {
            pendingRange = safeTarget...safeTarget
        } else {
            statusByBook[bookID] = AICompanionBookCollectionStatus(
                phase: .upToDate,
                startChapterIndex: safeTarget,
                targetChapterIndex: safeTarget,
                message: "已收录至第 \(safeTarget + 1) 章"
            )
            return
        }

        // Capture lightweight Sendable descriptors on MainActor before off-main disk IO.
        let descriptors: [AIReadingContext.ChapterDiskDescriptor] = sortedChapters
            .filter { $0.index >= pendingRange.lowerBound && $0.index <= pendingRange.upperBound }
            .map {
                AIReadingContext.ChapterDiskDescriptor(
                    index: $0.index,
                    title: $0.title,
                    cachedContent: $0.cachedContent,
                    byteOffset: $0.byteOffset,
                    byteLength: $0.byteLength,
                    url: $0.url
                )
            }
        let sourceType = book.sourceType
        let bookTitle = book.title
        let currentReadFallback = currentChapterReadText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetTitle = sortedChapters.first(where: { $0.index == safeTarget })?.title ?? "第 \(safeTarget + 1) 章"

        let config: AICompanionRequestConfiguration
        do {
            config = try companionStore.captureRequestConfiguration(tier: .fast)
        } catch {
            statusByBook[bookID] = AICompanionBookCollectionStatus(
                phase: .failed,
                startChapterIndex: pendingRange.lowerBound,
                targetChapterIndex: pendingRange.upperBound,
                message: error.localizedDescription
            )
            return
        }

        statusByBook[bookID] = AICompanionBookCollectionStatus(
            phase: .collecting,
            startChapterIndex: pendingRange.lowerBound,
            targetChapterIndex: pendingRange.upperBound,
            completedBatchCount: 0,
            totalBatchCount: 1,
            currentBatchLabel: pendingRange.lowerBound == pendingRange.upperBound
                ? "第\(pendingRange.upperBound + 1)章"
                : "第\(pendingRange.lowerBound + 1)–\(pendingRange.upperBound + 1)章",
            message: "正在读取未收集章节…",
            isSilent: silent
        )

        activeTasks[bookID]?.cancel()
        activeTasks[bookID] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.activeTasks.removeValue(forKey: bookID) }

            let diskLoaded = await Task.detached(priority: .userInitiated) {
                AIReadingContext.loadReadableChaptersOffMain(
                    bookID: bookID,
                    sourceType: sourceType,
                    descriptors: descriptors,
                    throughChapterIndex: pendingRange.upperBound
                )
                .filter { $0.index >= pendingRange.lowerBound && $0.index <= pendingRange.upperBound }
            }.value

            let boundary = Self.applyReaderReadBoundary(
                loadedChapters: diskLoaded,
                targetChapterIndex: safeTarget,
                targetChapterTitle: targetTitle,
                currentChapterReadText: currentChapterReadText,
                pendingLowerBound: pendingRange.lowerBound
            )
            let loaded = boundary.chapters

            let batches = Self.buildBatches(chapters: loaded)
            guard !batches.isEmpty else {
                let emptyMsg = (currentChapterReadText != nil && currentReadFallback.isEmpty)
                    ? "当前章节尚未显示可收集正文，请先阅读后再收集"
                    : "未找到已缓存章节正文，请先阅读或缓存章节"
                self.statusByBook[bookID] = AICompanionBookCollectionStatus(
                    phase: .failed,
                    startChapterIndex: pendingRange.lowerBound,
                    targetChapterIndex: pendingRange.upperBound,
                    message: emptyMsg
                )
                return
            }

            var totalChars = 0
            var totalClues = 0
            var totalCodex = 0
            var totalDigests = 0

            for (idx, batch) in batches.enumerated() {
                if Task.isCancelled { return }
                let mascotLabel = AICompanionMascotStore.shared.activeDisplayName
                let liveBookTitle = PrivateBookshelfStore.shared.isPrivate(bookID) ? "私密藏书" : bookTitle
                GuanyeLiveActivityManager.shared.startOrUpdate(
                    kind: .aiCollect,
                    title: "\(mascotLabel) · \(liveBookTitle)",
                    subtitle: "正在收集 \(batch.rangeLabel)",
                    progress: Double(idx) / Double(max(1, batches.count)),
                    statusBadge: "\(idx + 1)/\(batches.count)"
                )
                self.statusByBook[bookID] = AICompanionBookCollectionStatus(
                    phase: .collecting,
                    startChapterIndex: pendingRange.lowerBound,
                    targetChapterIndex: pendingRange.upperBound,
                    completedBatchCount: idx,
                    totalBatchCount: batches.count,
                    currentBatchLabel: batch.rangeLabel,
                    addedCharacters: totalChars,
                    addedClues: totalClues,
                    addedCodex: totalCodex,
                    addedDigests: totalDigests,
                    message: batches.count > 1
                        ? "正在收集 \(batch.rangeLabel)（\(idx + 1)/\(batches.count)）…"
                        : "正在收集 \(batch.rangeLabel)…",
                    isSilent: silent
                )

                let existingChars = BookCharacterStore.entries(
                    bookID: bookID,
                    throughChapterIndex: batch.endChapterIndex,
                    in: modelContext
                )
                let existingClues = self.clueStore.clues(for: bookID).filter { $0.chapterIndex <= batch.endChapterIndex }
                let existingCodex = self.codexStore.entries(for: bookID, throughChapterIndex: batch.endChapterIndex)

                let prompt = Self.buildUnifiedExtractionPrompt(
                    bookTitle: bookTitle,
                    batch: batch,
                    existingCharacters: existingChars,
                    existingClues: existingClues,
                    existingCodex: existingCodex
                )

                do {
                    let reply = try await self.companionStore.askWithPrompt(
                        systemPrompt: prompt.system,
                        userPrompt: prompt.user,
                        maxTokens: 1_800,
                        tier: .fast,
                        configuration: config,
                        usageContext: AICompanionUsageContext(
                            bookID: bookID,
                            bookTitle: bookTitle,
                            taskTag: "精灵收集(\(batch.rangeLabel))"
                        )
                    )
                    if Task.isCancelled { return }

                    let parsed = AICompanionBatchExtractionResult.parse(reply)
                    let batchDelta = self.persistBatchResult(
                        parsed,
                        bookID: bookID,
                        bookTitle: bookTitle,
                        batch: batch,
                        isTargetPartiallyRead: boundary.isTargetPartiallyRead,
                        safeTarget: safeTarget,
                        modelContext: modelContext
                    )
                    totalChars += batchDelta.characters
                    totalClues += batchDelta.clues
                    totalCodex += batchDelta.codex
                    totalDigests += batchDelta.digests

                    // Commit watermark per batch so partial progress survives cancellation or network errors,
                    // never marking a partially-read current chapter as fully collected.
                    let batchWatermarkTarget = boundary.isTargetPartiallyRead
                        ? min(batch.endChapterIndex, safeTarget - 1)
                        : batch.endChapterIndex
                    if batchWatermarkTarget >= pendingRange.lowerBound && batchWatermarkTarget >= 0 {
                        self.memoryStore.recordCollectionWatermark(
                            bookID: bookID,
                            throughChapterIndex: batchWatermarkTarget,
                            addedCharacters: batchDelta.characters,
                            addedClues: batchDelta.clues,
                            addedCodex: batchDelta.codex,
                            addedDigests: batchDelta.digests
                        )
                    }
                } catch {
                    if Task.isCancelled { return }
                    let partialHint = idx > 0 ? "（已完成前 \(idx) 批）" : ""
                    self.statusByBook[bookID] = AICompanionBookCollectionStatus(
                        phase: .failed,
                        startChapterIndex: pendingRange.lowerBound,
                        targetChapterIndex: pendingRange.upperBound,
                        completedBatchCount: idx,
                        totalBatchCount: batches.count,
                        currentBatchLabel: batch.rangeLabel,
                        addedCharacters: totalChars,
                        addedClues: totalClues,
                        addedCodex: totalCodex,
                        addedDigests: totalDigests,
                        message: "收集中断\(partialHint)：\(error.localizedDescription)"
                    )
                    GuanyeLiveActivityManager.shared.end(kind: .aiCollect, finalSubtitle: "收集中断\(partialHint)")
                    return
                }
            }

            // Ensure watermark covers completed chapters up to `watermarkCeiling` without prematurely marking a partial target chapter done.
            if let finalWatermarkTarget = boundary.watermarkCeiling {
                self.memoryStore.recordCollectionWatermark(
                    bookID: bookID,
                    throughChapterIndex: finalWatermarkTarget,
                    addedCharacters: totalChars,
                    addedClues: totalClues,
                    addedCodex: totalCodex,
                    addedDigests: totalDigests
                )
            }

            // Opt-in auto portrait generation for newly collected characters (off by default to protect API quota).
            if totalChars > 0 && CharacterAvatarStore.shared.autoGenerateOnCollect {
                let latestChars = BookCharacterStore.entries(
                    bookID: bookID,
                    throughChapterIndex: pendingRange.upperBound,
                    in: modelContext
                )
                CharacterAvatarStore.shared.generateMissingAvatars(
                    for: latestChars,
                    bookID: bookID,
                    bookTitle: bookTitle,
                    bookIntro: book.intro,
                    maxCount: 3
                )
            }

            let completionMessage: String
            if boundary.isTargetPartiallyRead {
                if currentReadFallback.isEmpty, let ceiling = boundary.watermarkCeiling {
                    completionMessage = "已收录至第 \(ceiling + 1) 章"
                } else {
                    completionMessage = "已收录至第 \(safeTarget + 1) 章当前已读页"
                }
            } else {
                completionMessage = "已收录至第 \(pendingRange.upperBound + 1) 章"
            }

            self.statusByBook[bookID] = AICompanionBookCollectionStatus(
                phase: .completed,
                startChapterIndex: pendingRange.lowerBound,
                targetChapterIndex: pendingRange.upperBound,
                completedBatchCount: batches.count,
                totalBatchCount: batches.count,
                currentBatchLabel: pendingRange.lowerBound == pendingRange.upperBound
                    ? "第\(pendingRange.upperBound + 1)章"
                    : "第\(pendingRange.lowerBound + 1)–\(pendingRange.upperBound + 1)章",
                addedCharacters: totalChars,
                addedClues: totalClues,
                addedCodex: totalCodex,
                addedDigests: totalDigests,
                message: completionMessage,
                isSilent: silent
            )
            let doneMascot = AICompanionMascotStore.shared.activeDisplayName
            let liveDoneBookTitle = PrivateBookshelfStore.shared.isPrivate(bookID) ? "私密藏书" : bookTitle
            GuanyeLiveActivityManager.shared.startOrUpdate(
                kind: .aiCollect,
                title: "\(doneMascot) · \(liveDoneBookTitle)",
                subtitle: "\(completionMessage)（+\(totalChars)人 +\(totalClues)伏笔）",
                progress: 1.0,
                statusBadge: "完成",
                isCompleted: true
            )
        }
    }

    private func persistBatchResult(
        _ parsed: AICompanionBatchExtractionResult,
        bookID: UUID,
        bookTitle: String,
        batch: AICompanionCollectionBatch,
        isTargetPartiallyRead: Bool,
        safeTarget: Int,
        modelContext: ModelContext
    ) -> (characters: Int, clues: Int, codex: Int, digests: Int) {
        var addedChars = 0
        if !parsed.characters.isEmpty {
            addedChars = (try? BookCharacterStore.merge(
                parsed.characters,
                bookID: bookID,
                bookTitle: bookTitle,
                chapterIndex: batch.endChapterIndex,
                into: modelContext
            )) ?? 0
            try? modelContext.save()
            if addedChars > 0 {
                TTSMultiCharacterCastStore.shared.syncIfEnabled(bookID: bookID, modelContext: modelContext)
            }
        }

        var addedClues = 0
        if !parsed.clues.isEmpty {
            let existing = clueStore.clues(for: bookID)
            let chapterTitle = batch.chapters.last?.title ?? "第 \(batch.endChapterIndex + 1) 章"
            for draft in parsed.clues {
                let norm = draft.note.lowercased()
                let duplicated = existing.contains {
                    let old = $0.note.lowercased()
                    return old == norm || old.contains(norm) || norm.contains(old)
                }
                guard !duplicated else { continue }
                clueStore.addClue(
                    bookID: bookID,
                    bookTitle: bookTitle,
                    chapterIndex: batch.endChapterIndex,
                    chapterTitle: chapterTitle,
                    excerpt: draft.excerpt,
                    note: draft.note,
                    category: draft.category
                )
                addedClues += 1
            }
        }

        var addedCodex = 0
        if !parsed.worldbuilding.isEmpty {
            let beforeCount = codexStore.entries(for: bookID).count
            for draft in parsed.worldbuilding {
                codexStore.add(
                    WorldbuildingEntry(
                        bookID: bookID,
                        category: draft.category,
                        name: draft.name,
                        summary: draft.summary,
                        tierRank: draft.tierRank,
                        firstSeenChapterIndex: batch.endChapterIndex
                    )
                )
            }
            addedCodex = max(0, codexStore.entries(for: bookID).count - beforeCount)
        }

        var addedDigests = 0
        if !parsed.summary.isEmpty {
            let digestEnd: Int?
            if isTargetPartiallyRead && batch.endChapterIndex >= safeTarget {
                let capped = safeTarget - 1
                digestEnd = (capped >= batch.startChapterIndex && capped >= 0) ? capped : nil
            } else {
                digestEnd = batch.endChapterIndex
            }
            if let digestEnd,
               memoryStore.upsertPlotDigest(
                bookID: bookID,
                startChapterIndex: batch.startChapterIndex,
                endChapterIndex: digestEnd,
                summary: parsed.summary
               ) != nil {
                addedDigests = 1
            }
        }

        return (addedChars, addedClues, addedCodex, addedDigests)
    }

    private nonisolated static func buildUnifiedExtractionPrompt(
        bookTitle: String,
        batch: AICompanionCollectionBatch,
        existingCharacters: [BookCharacterEntry],
        existingClues: [ForeshadowingClue],
        existingCodex: [WorldbuildingEntry]
    ) -> (system: String, user: String) {
        let sampleText = batch.chapters.map(\.text).joined(separator: "\n")
        let genre = BookWorldbuildingGenre.detect(bookTitle: bookTitle, sampleText: sampleText, entries: existingCodex)
        let codexCategories = WorldbuildingCategory.allCases.map { $0.displayName(for: genre) }.joined(separator: "/")

        let system = """
        你是「观页」书房的 AI 伴读档案收集助手。严格只依据提供的已读正文片段提炼资料，绝不编造或剧透未读剧情。
        请严格按以下 4 个区块输出（没有新增内容的区块写「无」即可，不要输出多余寒暄）：

        [人物]
        姓名｜身份与关系：一句话说明（含阵营/关系/近期动向）｜别名：别名1、别名2

        [伏笔]
        类别（伏笔线索/未解悬念/世界规则/人物隐情）｜一句话线索描述｜原文关键词（可选）

        [设定]
        名称｜类别（\(codexCategories)）｜一句话简介
        （注意：必须贴合本书题材，严禁跨题材错贴标签；只收录持久有效的专有名词设定，不把临时议题、口头提议或单章工作计划/时间表收录为设定。）

        [摘要]
        用 120–240 字浓缩本段章节的核心事件推进、关键转折与人物状态变化。
        """

        let knownChars = existingCharacters.prefix(25).map(\.name).joined(separator: "、")
        let knownClues = existingClues.prefix(12).map { String($0.note.prefix(24)) }.joined(separator: "；")
        let knownCodex = existingCodex.prefix(25).map(\.name).joined(separator: "、")
        let chapterBody = batch.chapters
            .map { "【\($0.title)】\n\($0.text)" }
            .joined(separator: "\n\n")

        let user = """
        书名：《\(bookTitle)》
        收集区间：\(batch.rangeLabel)
        已知人物（仅补充新登场或有重要身份/关系更新者）：\(knownChars.isEmpty ? "无" : knownChars)
        已知伏笔（避免重复）：\(knownClues.isEmpty ? "无" : knownClues)
        已知设定（避免重复）：\(knownCodex.isEmpty ? "无" : knownCodex)

        正文内容：
        \(chapterBody)
        """
        return (system, user)
    }
}
