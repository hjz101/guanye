import CryptoKit
import SwiftData
import SwiftUI

struct LocalBookHashDuplicateGroup: Identifiable, Sendable, Equatable {
    let sha256: String
    let bookIDs: [UUID]
    let singleCopyBytes: Int64

    var id: String { sha256 }
    var reclaimableBytes: Int64 {
        singleCopyBytes * Int64(max(0, bookIDs.count - 1))
    }
}

/// Computes streaming SHA-256 hashes over local book content files (TXT/EPUB/PDF/CBZ/Audio)
/// to catch identical duplicate imports even when book titles or filenames differ.
enum LocalBookHashDeduplicator {
    static func computeContentHash(
        for bookID: UUID,
        sourceType: BookSourceType,
        root: URL? = nil
    ) -> (sha256: String, sizeBytes: Int64)? {
        let fm = FileManager.default
        let filesToHash: [URL]
        switch sourceType {
        case .localTXT:
            let url = LocalFileStorage.normalizedTXTURL(for: bookID, root: root)
            guard fm.fileExists(atPath: url.path) else { return nil }
            filesToHash = [url]
        case .localPDF:
            let url = LocalFileStorage.pdfCopyURL(for: bookID, root: root)
            guard fm.fileExists(atPath: url.path) else { return nil }
            filesToHash = [url]
        case .localEPUB, .localCBZ, .localAudio:
            let dir = (root ?? LocalFileStorage.booksRootDirectory)
                .appendingPathComponent(bookID.uuidString, isDirectory: true)
            guard let enumerator = fm.enumerator(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { return nil }
            var collected: [URL] = []
            for case let fileURL as URL in enumerator {
                let name = fileURL.lastPathComponent
                if name.hasPrefix("custom_cover_") { continue }
                if (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    collected.append(fileURL)
                }
            }
            guard !collected.isEmpty else { return nil }
            filesToHash = collected.sorted { $0.path < $1.path }
        default:
            return nil
        }

        var hasher = SHA256()
        var totalBytes: Int64 = 0
        for fileURL in filesToHash {
            guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
            defer { try? handle.close() }
            while let chunk = try? handle.read(upToCount: 65_536), !chunk.isEmpty {
                hasher.update(data: chunk)
                totalBytes += Int64(chunk.count)
            }
        }
        guard totalBytes > 0 else { return nil }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (hex, totalBytes)
    }

    static func findDuplicateGroups(
        candidates: [(id: UUID, sourceType: BookSourceType)],
        root: URL? = nil
    ) -> [LocalBookHashDuplicateGroup] {
        var byHash: [String: (ids: [UUID], singleBytes: Int64)] = [:]
        for item in candidates {
            guard let hashed = computeContentHash(for: item.id, sourceType: item.sourceType, root: root) else {
                continue
            }
            if var existing = byHash[hashed.sha256] {
                existing.ids.append(item.id)
                byHash[hashed.sha256] = existing
            } else {
                byHash[hashed.sha256] = ([item.id], hashed.sizeBytes)
            }
        }
        return byHash
            .filter { $0.value.ids.count > 1 }
            .map { hash, entry in
                LocalBookHashDuplicateGroup(
                    sha256: hash,
                    bookIDs: entry.ids,
                    singleCopyBytes: entry.singleBytes
                )
            }
            .sorted { $0.reclaimableBytes > $1.reclaimableBytes }
    }
}

/// Bookshelf Health Check: detects duplicate books (same title across local/online sources,
/// plus SHA-256 identical local file duplicates), merges reading progress + highlights + bookmarks cleanly,
/// and auto-categorizes ungrouped books.
struct BookshelfHealthCheckSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) private var themeManager

    let books: [Book]

    @State private var statusBanner: String? = nil
    @State private var hashDuplicateGroups: [LocalBookHashDuplicateGroup] = []
    @State private var isHashingLocalBooks: Bool = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private struct DuplicateCluster: Identifiable {
        let key: String
        let books: [Book]
        var id: String { key }
    }

    private var shelfBooks: [Book] {
        books.filter(\.isInBookshelf)
    }

    private var duplicateClusters: [DuplicateCluster] {
        var buckets: [String: [Book]] = [:]
        for book in shelfBooks {
            let normTitle = book.title
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: "《", with: "")
                .replacingOccurrences(of: "》", with: "")
            guard !normTitle.isEmpty else { continue }
            let key = "\(normTitle)|\(book.resolvedMediaCategory.rawValue)"
            buckets[key, default: []].append(book)
        }
        return buckets
            .filter { $0.value.count > 1 }
            .map { key, list in
                let sorted = list.sorted { lhs, rhs in
                    if lhs.currentChapterIndex != rhs.currentChapterIndex {
                        return lhs.currentChapterIndex > rhs.currentChapterIndex
                    }
                    return lhs.totalChapters > rhs.totalChapters
                }
                return DuplicateCluster(key: key, books: sorted)
            }
            .sorted { ($0.books.first?.title ?? "") < ($1.books.first?.title ?? "") }
    }

    private var autoGroupSuggestions: [(book: Book, suggestedGroup: String)] {
        shelfBooks
            .filter { $0.shelfGroup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .compactMap { book in
                guard let group = Self.classifyGenre(for: book) else { return nil }
                return (book, group)
            }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summaryCard

                    if let statusBanner {
                        Text(statusBanner)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studyCard(palette, cornerRadius: 12)
                    }

                    duplicatesSection
                    localHashDuplicatesSection
                    autoGroupingSection
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("书架一键体检")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await scanLocalFileHashes()
            }
        }
    }

    private var summaryCard: some View {
        HStack(spacing: 10) {
            metricTile(title: "藏书总数", value: "\(shelfBooks.count)")
            metricTile(title: "疑似重复", value: "\(duplicateClusters.count) 组", accent: !duplicateClusters.isEmpty)
            metricTile(title: "待智能分组", value: "\(autoGroupSuggestions.count) 册", accent: !autoGroupSuggestions.isEmpty)
        }
    }

    private func metricTile(title: String, value: String, accent: Bool = false) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(accent ? palette.accent : palette.inkPrimary)
            Text(title)
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .studyCard(palette, cornerRadius: 14)
    }

    private var duplicatesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("重复书籍检测与合并", systemImage: "doc.on.doc")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if !duplicateClusters.isEmpty {
                    Button("全部合并") {
                        mergeAllDuplicates()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                }
            }

            if duplicateClusters.isEmpty {
                Text("书架很整洁，未发现同名重复藏书。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
            } else {
                ForEach(duplicateClusters) { cluster in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("《\(cluster.books.first?.title ?? "")》")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            Button("合并保留高进度") {
                                mergeCluster(cluster)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.primaryButtonBg, in: Capsule())
                            .buttonStyle(.plain)
                        }

                        ForEach(Array(cluster.books.enumerated()), id: \.element.id) { idx, book in
                            HStack(spacing: 8) {
                                Text(idx == 0 ? "保留" : "并入")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(idx == 0 ? palette.accent : palette.inkMuted)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(idx == 0 ? palette.accent.opacity(0.14) : palette.cardElevated, in: Capsule())
                                Text("\(book.sourceType.rawValue) · 第 \(book.currentChapterIndex + 1)/\(max(1, book.totalChapters)) 章")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.inkSecondary)
                                Spacer()
                            }
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 14)
                }
            }
        }
    }

    private var resolvedHashClusters: [(group: LocalBookHashDuplicateGroup, cluster: DuplicateCluster)] {
        let byID = Dictionary(shelfBooks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return hashDuplicateGroups.compactMap { group in
            let found = group.bookIDs.compactMap { byID[$0] }
            guard found.count > 1 else { return nil }
            let sorted = found.sorted { lhs, rhs in
                if lhs.currentChapterIndex != rhs.currentChapterIndex {
                    return lhs.currentChapterIndex > rhs.currentChapterIndex
                }
                return lhs.totalChapters > rhs.totalChapters
            }
            return (group, DuplicateCluster(key: "hash:\(group.sha256)", books: sorted))
        }
    }

    private var localHashDuplicatesSection: some View {
        let clusters = resolvedHashClusters
        let totalReclaimable = clusters.reduce(Int64(0)) { $0 + $1.group.reclaimableBytes }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("本地文件 SHA-256 哈希查重", systemImage: "number.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if isHashingLocalBooks {
                    ProgressView().controlSize(.mini).tint(palette.accent)
                } else if !clusters.isEmpty {
                    Text("可释放 \(ByteCountFormatter.string(fromByteCount: totalReclaimable, countStyle: .file))")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
            }

            if isHashingLocalBooks {
                Text("正在后台计算本地书文件内容哈希（即使改名重复导入也能识别）…")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
            } else if clusters.isEmpty {
                Text("本地书库无内容完全相同的重复文件。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
            } else {
                ForEach(clusters, id: \.group.id) { entry in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("内容完全相同 · \(entry.cluster.books.count) 份")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text("SHA-256: \(entry.group.sha256.prefix(12))… · 可释放 \(ByteCountFormatter.string(fromByteCount: entry.group.reclaimableBytes, countStyle: .file))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.inkSecondary)
                            }
                            Spacer()
                            Button("合并释放空间") {
                                mergeCluster(entry.cluster)
                                Task { await scanLocalFileHashes() }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.primaryButtonBg, in: Capsule())
                            .buttonStyle(.plain)
                        }

                        ForEach(Array(entry.cluster.books.enumerated()), id: \.element.id) { idx, book in
                            HStack(spacing: 8) {
                                Text(idx == 0 ? "保留" : "清理")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(idx == 0 ? palette.accent : palette.inkMuted)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(idx == 0 ? palette.accent.opacity(0.14) : palette.cardElevated, in: Capsule())
                                Text("《\(book.title)》· 第 \(book.currentChapterIndex + 1)/\(max(1, book.totalChapters)) 章")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(1)
                                Spacer()
                            }
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 14)
                }
            }
        }
    }

    private func scanLocalFileHashes() async {
        let localCandidates = shelfBooks
            .filter { WebDAVSyncService.isLocalBookSourceType($0.sourceTypeRaw) }
            .map { ($0.id, $0.sourceType) }
        guard localCandidates.count >= 2 else {
            hashDuplicateGroups = []
            return
        }
        isHashingLocalBooks = true
        defer { isHashingLocalBooks = false }
        let groups = await Task.detached(priority: .utility) {
            LocalBookHashDeduplicator.findDuplicateGroups(candidates: localCandidates)
        }.value
        if !Task.isCancelled {
            hashDuplicateGroups = groups
        }
    }

    private var autoGroupingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("未分组书籍智能归类", systemImage: "folder.badge.gearshape")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if !autoGroupSuggestions.isEmpty {
                    Button("一键应用分组") {
                        applyAutoGrouping()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                }
            }

            if autoGroupSuggestions.isEmpty {
                Text("所有可识别题材的藏书均已归入分组。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 14)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(autoGroupSuggestions.prefix(15), id: \.book.id) { item in
                        HStack {
                            Text(item.book.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text("→ \(item.suggestedGroup)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                    }
                    if autoGroupSuggestions.count > 15 {
                        Text("另有 \(autoGroupSuggestions.count - 15) 册将一同归类…")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .padding(14)
                .studyCard(palette, cornerRadius: 14)
            }
        }
    }

    private func mergeAllDuplicates() {
        let count = duplicateClusters.count
        for cluster in duplicateClusters {
            mergeCluster(cluster)
        }
        statusBanner = "已完成 \(count) 组重复藏书的进度与笔记合并。"
    }

    private func mergeCluster(_ cluster: DuplicateCluster) {
        guard let primary = cluster.books.first, cluster.books.count > 1 else { return }
        let duplicates = Array(cluster.books.dropFirst())
        let allNotes = (try? modelContext.fetch(FetchDescriptor<LocalReaderNote>())) ?? []

        var removedIDs: [UUID] = []
        for dup in duplicates {
            if dup.currentChapterIndex > primary.currentChapterIndex
                || (dup.currentChapterIndex == primary.currentChapterIndex && dup.currentCharOffset > primary.currentCharOffset) {
                primary.currentChapterIndex = dup.currentChapterIndex
                primary.currentCharOffset = dup.currentCharOffset
            }
            if dup.audioResumeSeconds > primary.audioResumeSeconds {
                primary.audioResumeSeconds = dup.audioResumeSeconds
            }
            if dup.lastReadAt > primary.lastReadAt {
                primary.lastReadAt = dup.lastReadAt
            }
            if dup.isPinned { primary.isPinned = true }
            if primary.shelfGroup.isEmpty && !dup.shelfGroup.isEmpty {
                primary.shelfGroup = dup.shelfGroup
            }
            for bm in dup.bookmarks {
                bm.book = primary
            }
            // Migrate reader notes from duplicate to primary book
            for note in allNotes where note.bookID == dup.id {
                note.bookID = primary.id
                note.bookTitle = primary.title
            }
            removedIDs.append(dup.id)
            modelContext.delete(dup)
        }
        do {
            try modelContext.save()
        } catch {
            statusBanner = "合并保存失败：\(error.localizedDescription)"
            return
        }
        for removedID in removedIDs {
            LocalFileStorage.deleteBookFiles(for: removedID)
            AudioEpisodeCache.shared.clearCache(for: removedID)
            MangaImageCache.shared.clearCache(for: removedID)
            VideoOfflineCacheService.shared.clearCache(for: removedID)
            AICompanionMemoryStore.shared.clearBookMemory(bookID: removedID)
            AICompanionSimulatedCommentsStore.shared.clearBook(bookID: removedID)
        }
        statusBanner = "已合并《\(primary.title)》的 \(duplicates.count) 个重复副本，保留最高阅读进度、书签与全部笔记。"
    }

    private func applyAutoGrouping() {
        let items = autoGroupSuggestions
        guard !items.isEmpty else { return }
        for item in items {
            item.book.shelfGroup = item.suggestedGroup
        }
        try? modelContext.save()
        statusBanner = "已为 \(items.count) 册藏书完成智能题材分组。"
    }

    static func classifyGenre(for book: Book) -> String? {
        if book.isAudioBook { return "有声听书" }
        if book.isMangaBook { return "漫画画集" }
        let haystack = "\(book.title) \(book.intro)"
        let rules: [(group: String, keywords: [String])] = [
            ("玄幻仙侠", ["修仙", "仙族", "仙侠", "剑道", "丹药", "灵气", "元婴", "宗门", "神通", "魔尊", "道果", "飞升", "玄幻", "异界", "大荒"]),
            ("历史架空", ["大明", "大宋", "大唐", "大汉", "三国", "春秋", "战国", "皇帝", "朝堂", "科举", "穿越", "民国", "乱世", "绍宋", "权谋"]),
            ("科幻未来", ["星际", "机甲", "赛博", "宇宙", "文明", "末世", "废土", "基因", "AI", "太空", "科幻", "进化"]),
            ("悬疑推理", ["诡异", "悬疑", "侦探", "凶案", "密室", "推理", "惊悚", "怪谈", "克苏鲁", "禁地", "鬼"]),
            ("都市生活", ["都市", "娱乐圈", "华娱", "重生", "神豪", "商业", "职场", "校园", "恋爱", "日常", "文娱"]),
            ("文学社科", ["历史", "哲学", "传记", "散文", "随笔", "经济", "心理", "社会", "思考", "艺术", "设计"])
        ]
        for rule in rules {
            if rule.keywords.contains(where: { haystack.localizedCaseInsensitiveContains($0) }) {
                return rule.group
            }
        }
        return nil
    }
}
