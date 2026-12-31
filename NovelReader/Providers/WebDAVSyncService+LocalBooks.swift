import Foundation
import SwiftData
import ZIPFoundation

extension WebDAVSyncService {
    static let maxSingleLocalBookBytes: Int64 = 120 * 1024 * 1024

    static func isLocalBookSourceType(_ raw: String) -> Bool {
        guard let type = BookSourceType(rawValue: raw) else { return false }
        switch type {
        case .localTXT, .localEPUB, .localPDF, .localCBZ, .localAudio:
            return true
        case .customAPI, .legadoSource, .legadoAudio, .legadoManga, .legadoVideo:
            return false
        }
    }

    static func localBookArchiveFilename(for bookID: UUID) -> String {
        "\(bookID.uuidString).zip"
    }

    func localBooksFolderURL() throws -> URL {
        try folderURL().appendingPathComponent("LocalBooks", isDirectory: true)
    }

    static func localBookDirectory(for bookID: UUID, root: URL? = nil) -> URL {
        (root ?? LocalFileStorage.booksRootDirectory)
            .appendingPathComponent(bookID.uuidString, isDirectory: true)
    }

    static func directorySizeBytes(at url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            total += Int64(size)
        }
        return total
    }

    static func directoryFingerprint(at url: URL) -> String {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return "0:0:0" }
        var totalSize: Int64 = 0
        var fileCount = 0
        var maxMtime: TimeInterval = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { continue }
            fileCount += 1
            totalSize += Int64(values.fileSize ?? 0)
            if let mtime = values.contentModificationDate?.timeIntervalSince1970, mtime > maxMtime {
                maxMtime = mtime
            }
        }
        return "\(totalSize):\(fileCount):\(Int(maxMtime))"
    }

    struct LocalBookSyncResult: Sendable {
        let uploadedCount: Int
        let skippedExistingCount: Int
        let skippedOversizedCount: Int
        let failedCount: Int
        var oversizedTitles: [String] = []
        var failedTitles: [String] = []

        var hasIncompleteBooks: Bool {
            skippedOversizedCount > 0 || failedCount > 0
        }
    }

    /// Incrementally uploads sandboxed local books (`TXT/EPUB/PDF/CBZ/Audio` + custom covers)
    /// into `<WebDAV>/LocalBooks/<bookID>.zip` using streaming `URLSession.upload(for:fromFile:)`.
    @MainActor
    func syncLocalBooksUp(
        for books: [Book],
        baseFraction: Double,
        spanFraction: Double,
        completedStages: [String],
        forceOverwrite: Bool = false,
        onProgress: (@MainActor @Sendable (WebDAVSyncProgress) -> Void)? = nil
    ) async -> LocalBookSyncResult {
        guard let booksDirURL = try? localBooksFolderURL() else {
            return LocalBookSyncResult(uploadedCount: 0, skippedExistingCount: 0, skippedOversizedCount: 0, failedCount: 0)
        }

        struct LocalUploadCandidate: Sendable {
            let id: UUID
            let title: String
            let archiveName: String
            let dirURL: URL
            let sizeBytes: Int64
            let fingerprint: String
        }

        var candidates: [LocalUploadCandidate] = []
        var oversized = 0
        var oversizedTitles: [String] = []
        for book in books where Self.isLocalBookSourceType(book.sourceTypeRaw) {
            let dir = Self.localBookDirectory(for: book.id)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            let size = Self.directorySizeBytes(at: dir)
            guard size > 0 else { continue }
            if size > Self.maxSingleLocalBookBytes {
                oversized += 1
                oversizedTitles.append(book.title)
                continue
            }
            candidates.append(LocalUploadCandidate(
                id: book.id,
                title: book.title,
                archiveName: Self.localBookArchiveFilename(for: book.id),
                dirURL: dir,
                sizeBytes: size,
                fingerprint: Self.directoryFingerprint(at: dir)
            ))
        }
        guard !candidates.isEmpty else {
            return LocalBookSyncResult(
                uploadedCount: 0,
                skippedExistingCount: 0,
                skippedOversizedCount: oversized,
                failedCount: 0,
                oversizedTitles: oversizedTitles
            )
        }

        onProgress?(WebDAVSyncProgress(
            phase: .syncingLocalBooks,
            currentItem: "检查云端本地书库目录…",
            overallFraction: baseFraction,
            stageCompleted: 0,
            stageTotal: candidates.count,
            completedStages: completedStages
        ))

        let mkcol = authorizedRequest(url: booksDirURL, method: "MKCOL")
        _ = try? await session.data(for: mkcol, delegate: SameOriginAuthRedirectDelegate())
        guard !Task.isCancelled else {
            return LocalBookSyncResult(
                uploadedCount: 0,
                skippedExistingCount: 0,
                skippedOversizedCount: oversized,
                failedCount: 0,
                oversizedTitles: oversizedTitles
            )
        }

        let scopeKey = (try? backupFileURL()).map { $0.absoluteString + "\n" + config.username } ?? config.username
        let storedFingerprints = await versionStore.fileFingerprints(bucket: "localBooks", for: scopeKey)
        let remoteFiles = forceOverwrite ? nil : await fetchRemoteChildFilenames(in: booksDirURL, folderLeafName: "LocalBooks")
        var pending: [(candidate: LocalUploadCandidate, isModified: Bool)] = []
        var skippedExisting = 0
        for item in candidates {
            let existsRemotely = remoteFiles?.contains(item.archiveName) ?? false
            let previousFP = storedFingerprints[item.archiveName]
            let isModified = (previousFP != nil && previousFP != item.fingerprint)
            if !forceOverwrite && existsRemotely && !isModified {
                if previousFP == nil {
                    await versionStore.setFileFingerprint(item.fingerprint, for: item.archiveName, bucket: "localBooks", scope: scopeKey)
                }
                skippedExisting += 1
            } else {
                pending.append((item, isModified))
            }
        }
        guard !pending.isEmpty else {
            return LocalBookSyncResult(
                uploadedCount: 0,
                skippedExistingCount: skippedExisting,
                skippedOversizedCount: oversized,
                failedCount: 0,
                oversizedTitles: oversizedTitles
            )
        }

        let total = pending.count
        var uploaded = 0
        var failed = 0
        var failedTitles: [String] = []
        var consecutiveFailures = 0

        for (idx, entry) in pending.enumerated() {
            let item = entry.candidate
            if Task.isCancelled { break }
            if consecutiveFailures >= 4 {
                let remaining = pending[idx...]
                failed += remaining.count
                failedTitles.append(contentsOf: remaining.map(\.candidate.title))
                break
            }
            let sizeDesc = ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file)
            let frac = baseFraction + spanFraction * (Double(idx) / Double(max(total, 1)))
            let verb = (forceOverwrite || entry.isModified) ? "增量更新" : "增量上传"
            onProgress?(WebDAVSyncProgress(
                phase: .syncingLocalBooks,
                currentItem: "\(verb)《\(item.title)》（\(sizeDesc)）",
                overallFraction: min(0.99, frac),
                stageCompleted: idx,
                stageTotal: total,
                completedStages: completedStages
            ))

            let ok = await uploadSingleLocalBookArchive(
                dirURL: item.dirURL,
                remoteURL: booksDirURL.appendingPathComponent(item.archiveName),
                needHeadCheck: !forceOverwrite && !entry.isModified && remoteFiles == nil
            )
            if ok {
                uploaded += 1
                consecutiveFailures = 0
                await versionStore.setFileFingerprint(item.fingerprint, for: item.archiveName, bucket: "localBooks", scope: scopeKey)
            } else {
                failed += 1
                failedTitles.append(item.title)
                consecutiveFailures += 1
            }
        }

        return LocalBookSyncResult(
            uploadedCount: uploaded,
            skippedExistingCount: skippedExisting,
            skippedOversizedCount: oversized,
            failedCount: failed,
            oversizedTitles: oversizedTitles,
            failedTitles: failedTitles
        )
    }

    private func uploadSingleLocalBookArchive(
        dirURL: URL,
        remoteURL: URL,
        needHeadCheck: Bool
    ) async -> Bool {
        if needHeadCheck {
            let headReq = authorizedRequest(url: remoteURL, method: "HEAD")
            if let (_, headResp) = try? await session.data(for: headReq, delegate: SameOriginAuthRedirectDelegate()),
               let http = headResp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                return true
            }
        }
        guard !Task.isCancelled else { return false }

        let tempZip = FileManager.default.temporaryDirectory
            .appendingPathComponent("guanye-dav-book-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: tempZip) }

        do {
            try await Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: tempZip)
                try FileManager.default.zipItem(at: dirURL, to: tempZip, shouldKeepParent: false)
            }.value
            try Task.checkCancellation()

            var putReq = authorizedRequest(url: remoteURL, method: "PUT")
            putReq.timeoutInterval = 120
            putReq.setValue("application/zip", forHTTPHeaderField: "Content-Type")
            let (_, resp) = try await session.upload(for: putReq, fromFile: tempZip, delegate: SameOriginAuthRedirectDelegate())
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                return true
            }
            return false
        } catch {
            return false
        }
    }

    /// Downloads missing local book archives from `<WebDAV>/LocalBooks/<bookID>.zip` and safely extracts them.
    @MainActor
    func syncLocalBooksDown(
        for bookDTOs: [BookBackupDTO],
        baseFraction: Double,
        spanFraction: Double,
        completedStages: [String],
        onProgress: (@MainActor @Sendable (WebDAVSyncProgress) -> Void)? = nil
    ) async -> Set<UUID> {
        guard let booksDirURL = try? localBooksFolderURL() else { return [] }

        let missingLocalDTOs = bookDTOs.filter { dto in
            guard Self.isLocalBookSourceType(dto.sourceTypeRaw) else { return false }
            let dir = Self.localBookDirectory(for: dto.id)
            return Self.directorySizeBytes(at: dir) == 0
        }
        guard !missingLocalDTOs.isEmpty else { return [] }

        onProgress?(WebDAVSyncProgress(
            phase: .restoringLocalBooks,
            currentItem: "检查云端本地书库…",
            overallFraction: baseFraction,
            stageCompleted: 0,
            stageTotal: missingLocalDTOs.count,
            completedStages: completedStages
        ))

        let remoteFiles = await fetchRemoteChildFilenames(in: booksDirURL, folderLeafName: "LocalBooks")
        let availableDTOs: [BookBackupDTO]
        if let remoteFiles {
            availableDTOs = missingLocalDTOs.filter { remoteFiles.contains(Self.localBookArchiveFilename(for: $0.id)) }
        } else {
            availableDTOs = missingLocalDTOs
        }
        guard !availableDTOs.isEmpty else { return [] }

        var restoredIDs = Set<UUID>()
        let total = availableDTOs.count
        var consecutiveFailures = 0

        for (idx, dto) in availableDTOs.enumerated() {
            if Task.isCancelled || consecutiveFailures >= 4 { break }
            let frac = baseFraction + spanFraction * (Double(idx) / Double(max(total, 1)))
            onProgress?(WebDAVSyncProgress(
                phase: .restoringLocalBooks,
                currentItem: "《\(dto.title)》",
                overallFraction: min(0.92, frac),
                stageCompleted: idx,
                stageTotal: total,
                completedStages: completedStages
            ))

            let remoteURL = booksDirURL.appendingPathComponent(Self.localBookArchiveFilename(for: dto.id))
            let ok = await downloadAndExtractLocalBookArchive(remoteURL: remoteURL, bookID: dto.id)
            if ok {
                restoredIDs.insert(dto.id)
                consecutiveFailures = 0
            } else {
                consecutiveFailures += 1
            }
        }
        return restoredIDs
    }

    static var localBookArchiveSafetyLimits: LocalArchiveSafety.Limits {
        let singleBookCap = UInt64(Self.maxSingleLocalBookBytes)
        return LocalArchiveSafety.Limits(
            maxFileBytes: singleBookCap,
            maxTotalBytes: singleBookCap * 2
        )
    }

    private func downloadAndExtractLocalBookArchive(remoteURL: URL, bookID: UUID) async -> Bool {
        var req = authorizedRequest(url: remoteURL, method: "GET")
        req.timeoutInterval = 120
        do {
            let (tempFileURL, response) = try await session.download(for: req, delegate: SameOriginAuthRedirectDelegate())
            defer { try? FileManager.default.removeItem(at: tempFileURL) }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return false
            }
            try Task.checkCancellation()
            let destDir = try LocalFileStorage.bookDirectory(for: bookID)
            let limits = Self.localBookArchiveSafetyLimits
            try await Task.detached(priority: .utility) {
                let archive = try Archive(url: tempFileURL, accessMode: .read)
                try LocalArchiveSafety.preflight(archive, destination: destDir, limits: limits)
                // Clean any partial empty directory before extracting verified entries.
                let fm = FileManager.default
                if let existing = try? fm.contentsOfDirectory(at: destDir, includingPropertiesForKeys: nil) {
                    for url in existing { try? fm.removeItem(at: url) }
                }
                try LocalArchiveSafety.extract(archive, to: destDir, limits: limits)
            }.value
            return true
        } catch {
            return false
        }
    }
}
