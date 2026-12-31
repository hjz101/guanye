import Foundation
import Observation
import SwiftData

// MARK: - Shared Inbox Envelope & Path Safety

enum ShareInboxPayloadKind: String, Codable, Sendable, Equatable {
    case webURL
    case plainText
    case file
}

struct ShareInboxPayload: Codable, Sendable, Equatable, Identifiable {
    let id: UUID
    let kind: ShareInboxPayloadKind
    let title: String
    let urlString: String?
    let textContent: String?
    let relativeFilePath: String?
    let originalFileName: String?
    let createdAt: Date
}

enum ShareInboxPathSafety {
    /// Rejects absolute paths, `..` traversal segments, backslashes, and null bytes.
    nonisolated static func isSafeRelativePath(_ rawPath: String) -> Bool {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~"),
              !trimmed.contains("\0"),
              !trimmed.contains("\\") else {
            return false
        }
        let components = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty else { return false }
        for segment in components {
            if segment.isEmpty || segment == "." || segment == ".." {
                return false
            }
        }
        return true
    }

    /// Resolves `relativePath` strictly inside `baseDirectory` and verifies canonical prefix containment.
    nonisolated static func validatedFileURL(
        baseDirectory: URL,
        relativePath: String
    ) -> URL? {
        guard isSafeRelativePath(relativePath) else { return nil }
        let canonicalBase = baseDirectory.resolvingSymlinksInPath().standardizedFileURL
        let candidate = canonicalBase.appendingPathComponent(relativePath)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let basePrefix = canonicalBase.path.hasSuffix("/") ? canonicalBase.path : canonicalBase.path + "/"
        guard candidate.path.hasPrefix(basePrefix) else { return nil }
        return candidate
    }
}

// MARK: - Share Inbox Coordinator

/// Drains items deposited by `NovelReaderShareExtension` in `<AppGroupContainer>/ShareInbox/`.
/// Gracefully degrades to a no-op when the App Group container is unavailable (e.g. unsigned or re-signed IPA builds).
@Observable
@MainActor
final class ShareInboxCoordinator {
    static let shared = ShareInboxCoordinator()
    nonisolated static let primaryAppGroupID = "group.com.novelreader.app"

    struct DrainResult: Sendable, Equatable {
        let importedArticlesCount: Int
        let forwardedFilesCount: Int
        let discardedInvalidCount: Int

        var totalProcessed: Int { importedArticlesCount + forwardedFilesCount }
    }

    private(set) var isDraining = false

    /// Returns the shared `ShareInbox/` directory when the App Group container is accessible,
    /// or `nil` without throwing when running under a signing profile without App Group access.
    nonisolated static func resolveSharedInboxDirectory(
        fileManager: FileManager = .default,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> URL? {
        var groupIDs = [primaryAppGroupID]
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            let derived = "group.\(bundleIdentifier)"
            if !groupIDs.contains(derived) {
                groupIDs.append(derived)
            }
        }
        for groupID in groupIDs {
            if let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                return container.appendingPathComponent("ShareInbox", isDirectory: true)
            }
        }
        return nil
    }

    /// Entry point invoked on `scenePhase == .active`.
    func drainIfAvailable(
        modelContext: ModelContext,
        onEnqueueFile: @escaping @MainActor (URL) -> Void
    ) {
        guard !isDraining else { return }
        guard let inboxDir = Self.resolveSharedInboxDirectory() else {
            // Unsigned / self-signed environment without App Group access: degrade silently.
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let result = await self.drainInbox(
                at: inboxDir,
                modelContext: modelContext,
                onEnqueueFile: onEnqueueFile
            )
            if result.importedArticlesCount > 0 {
                let msg = result.importedArticlesCount == 1
                    ? "已从系统分享收件箱静默导入 1 篇稍后阅读文章"
                    : "已从系统分享收件箱静默导入 \(result.importedArticlesCount) 篇稍后阅读文章"
                ExternalImportFeedbackStore.shared.succeed(category: .book, message: msg)
            }
        }
    }

    /// Testable inbox drain pipeline supporting custom directories, storage roots, and article fetchers.
    @discardableResult
    func drainInbox(
        at inboxDirectory: URL,
        modelContext: ModelContext,
        storageRoot: URL? = nil,
        fileManager: FileManager = .default,
        fetchArticle: @escaping @Sendable (String) async throws -> ExtractedWebArticle = { urlStr in
            try await WebArticleImporter.fetchAndExtract(urlString: urlStr)
        },
        onEnqueueFile: @escaping @MainActor (URL) -> Void
    ) async -> DrainResult {
        guard !isDraining else {
            return DrainResult(importedArticlesCount: 0, forwardedFilesCount: 0, discardedInvalidCount: 0)
        }
        guard fileManager.fileExists(atPath: inboxDirectory.path) else {
            return DrainResult(importedArticlesCount: 0, forwardedFilesCount: 0, discardedInvalidCount: 0)
        }

        isDraining = true
        defer { isDraining = false }

        let entries = (try? fileManager.contentsOfDirectory(
            at: inboxDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let jsonURLs = entries.filter {
            $0.pathExtension.lowercased() == "json"
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        guard !jsonURLs.isEmpty else {
            Self.pruneOrphanSharedFiles(in: inboxDirectory, fileManager: fileManager)
            return DrainResult(importedArticlesCount: 0, forwardedFilesCount: 0, discardedInvalidCount: 0)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var decodedItems: [(url: URL, payload: ShareInboxPayload)] = []
        var discarded = 0

        for jsonURL in jsonURLs {
            guard let data = try? Data(contentsOf: jsonURL),
                  let payload = try? decoder.decode(ShareInboxPayload.self, from: data) else {
                try? fileManager.removeItem(at: jsonURL)
                discarded += 1
                continue
            }
            decodedItems.append((jsonURL, payload))
        }

        decodedItems.sort { $0.payload.createdAt < $1.payload.createdAt }

        var importedArticles = 0
        var forwardedFiles = 0

        for item in decodedItems {
            let payload = item.payload
            switch payload.kind {
            case .webURL:
                guard let urlStr = payload.urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !urlStr.isEmpty else {
                    try? fileManager.removeItem(at: item.url)
                    discarded += 1
                    continue
                }
                do {
                    let article = try await fetchArticle(urlStr)
                    _ = try WebArticleImporter.saveToBookshelf(
                        article,
                        shelfGroup: "稍后阅读",
                        modelContext: modelContext,
                        storageRoot: storageRoot
                    )
                    importedArticles += 1
                    try? fileManager.removeItem(at: item.url)
                } catch {
                    let age = Date.now.timeIntervalSince(payload.createdAt)
                    let isTransientNetworkError: Bool = {
                        if error is URLError { return true }
                        if case WebArticleExtractor.ExtractionError.networkFailure = error { return true }
                        return false
                    }()
                    let fallbackBody = (payload.textContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    // Keep `.webURL` shares queued up to 7 days on transient offline/network errors unless
                    // `textContent` already holds a full clipped article passage (> 260 chars).
                    if isTransientNetworkError && age < 7 * 86_400 && fallbackBody.count <= 260 {
                        continue
                    }
                    if !fallbackBody.isEmpty {
                        let fallbackTitle = payload.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? urlStr
                            : payload.title
                        let article = ExtractedWebArticle(
                            title: fallbackTitle,
                            author: "系统分享剪藏",
                            siteName: "稍后阅读",
                            sourceURL: urlStr,
                            excerpt: String(fallbackBody.prefix(140)),
                            bodyText: fallbackBody,
                            wordCount: fallbackBody.filter { !$0.isWhitespace && !$0.isNewline }.count,
                            coverImageURL: nil
                        )
                        if (try? WebArticleImporter.saveToBookshelf(
                            article,
                            shelfGroup: "稍后阅读",
                            modelContext: modelContext,
                            storageRoot: storageRoot
                        )) != nil {
                            importedArticles += 1
                            try? fileManager.removeItem(at: item.url)
                            continue
                        }
                    }
                    if isTransientNetworkError && age < 7 * 86_400 {
                        continue
                    }
                    try? fileManager.removeItem(at: item.url)
                    discarded += 1
                }

            case .plainText:
                let body = (payload.textContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !body.isEmpty else {
                    try? fileManager.removeItem(at: item.url)
                    discarded += 1
                    continue
                }
                let title = payload.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "剪藏文本"
                    : payload.title
                let wordCount = body.filter { !$0.isWhitespace && !$0.isNewline }.count
                let article = ExtractedWebArticle(
                    title: title,
                    author: "系统分享剪藏",
                    siteName: "稍后阅读",
                    sourceURL: "share-inbox:\(payload.id.uuidString)",
                    excerpt: String(body.prefix(140)),
                    bodyText: body,
                    wordCount: wordCount,
                    coverImageURL: nil
                )
                if (try? WebArticleImporter.saveToBookshelf(
                    article,
                    shelfGroup: "稍后阅读",
                    modelContext: modelContext,
                    storageRoot: storageRoot
                )) != nil {
                    importedArticles += 1
                } else {
                    discarded += 1
                }
                try? fileManager.removeItem(at: item.url)

            case .file:
                guard let relPath = payload.relativeFilePath,
                      let validatedURL = ShareInboxPathSafety.validatedFileURL(
                        baseDirectory: inboxDirectory,
                        relativePath: relPath
                      ),
                      fileManager.fileExists(atPath: validatedURL.path) else {
                    try? fileManager.removeItem(at: item.url)
                    discarded += 1
                    continue
                }
                let stagingDir = fileManager.temporaryDirectory
                    .appendingPathComponent("ShareInboxStaging/\(UUID().uuidString)", isDirectory: true)
                let cleanName = (payload.originalFileName ?? validatedURL.lastPathComponent)
                    .replacingOccurrences(of: "/", with: "_")
                    .replacingOccurrences(of: "..", with: "_")
                let stagedFile = stagingDir.appendingPathComponent(cleanName.isEmpty ? "shared_file.dat" : cleanName)
                do {
                    try fileManager.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                    if fileManager.fileExists(atPath: stagedFile.path) {
                        try fileManager.removeItem(at: stagedFile)
                    }
                    try fileManager.copyItem(at: validatedURL, to: stagedFile)
                    onEnqueueFile(stagedFile)
                    forwardedFiles += 1
                    try? fileManager.removeItem(at: validatedURL)
                    try? fileManager.removeItem(at: item.url)
                } catch {
                    try? fileManager.removeItem(at: stagingDir)
                    try? fileManager.removeItem(at: validatedURL)
                    try? fileManager.removeItem(at: item.url)
                    discarded += 1
                }
            }
        }

        Self.pruneOrphanSharedFiles(in: inboxDirectory, fileManager: fileManager)

        return DrainResult(
            importedArticlesCount: importedArticles,
            forwardedFilesCount: forwardedFiles,
            discardedInvalidCount: discarded
        )
    }

    /// Opportunistically deletes orphan files in `<ShareInbox>/Files/` older than 24 hours
    /// that are not referenced by any remaining `.json` envelope in `<ShareInbox>/`.
    private static func pruneOrphanSharedFiles(
        in inboxDirectory: URL,
        fileManager: FileManager
    ) {
        let filesDir = inboxDirectory.appendingPathComponent("Files", isDirectory: true)
        guard let fileURLs = try? fileManager.contentsOfDirectory(
            at: filesDir,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ), !fileURLs.isEmpty else {
            return
        }

        let remainingEntries = (try? fileManager.contentsOfDirectory(
            at: inboxDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var referencedFileNames = Set<String>()
        for entry in remainingEntries where entry.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: entry),
               let payload = try? decoder.decode(ShareInboxPayload.self, from: data),
               let relPath = payload.relativeFilePath {
                let refName = (relPath as NSString).lastPathComponent
                if !refName.isEmpty {
                    referencedFileNames.insert(refName)
                }
            } else {
                let stem = entry.deletingPathExtension().lastPathComponent
                if !stem.isEmpty {
                    for candidate in fileURLs where candidate.lastPathComponent.hasPrefix(stem) {
                        referencedFileNames.insert(candidate.lastPathComponent)
                    }
                }
            }
        }

        let cutoff = Date.now.addingTimeInterval(-86_400)
        for fileURL in fileURLs {
            let fileName = fileURL.lastPathComponent
            guard !referencedFileNames.contains(fileName) else { continue }
            let rv = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let modifiedAt = rv?.contentModificationDate ?? rv?.creationDate
            if let modifiedAt, modifiedAt < cutoff {
                try? fileManager.removeItem(at: fileURL)
            }
        }
    }
}
