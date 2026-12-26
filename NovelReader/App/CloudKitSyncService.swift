import CloudKit
import CryptoKit
import Foundation
import Observation
import SwiftData

/// Incremental iCloud (CloudKit Private Database) sync for bookshelf reading progress,
/// shelf groups, pinned flags, and reading status.
/// Verifies actual binary CloudKit entitlements before ever touching `CKContainer.default()`,
/// so unsigned / sideloaded / personal-team builds degrade gracefully without throwing `CKException`.
@Observable
@MainActor
final class CloudKitSyncService {
    static let shared = CloudKitSyncService()

    private enum Keys {
        static let enabled = "icloud.cloudkitSync.enabled.v1"
        static let lastSyncAt = "icloud.cloudkitSync.lastSyncAt.v1"
        static let lastSyncedCount = "icloud.cloudkitSync.lastSyncedCount.v1"
    }

    private let defaults: UserDefaults
    private static let recordType = "GuanyeBookProgress"

    /// Cached once per launch by inspecting the running binary's embedded code-signature entitlements.
    let hasCloudKitEntitlement: Bool

    var isEnabled: Bool {
        didSet {
            let clamped = hasCloudKitEntitlement ? isEnabled : false
            if isEnabled != clamped {
                isEnabled = clamped
                return
            }
            defaults.set(isEnabled, forKey: Keys.enabled)
        }
    }
    private(set) var isSyncing = false
    private(set) var accountStatusText = "未检测"
    private(set) var isAccountAvailable = false
    private(set) var lastSyncAt: Date?
    private(set) var lastSyncedCount: Int
    private(set) var lastMessage: String = ""

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let entitled = Self.detectCloudKitEntitlement()
        self.hasCloudKitEntitlement = entitled
        let storedEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? false
        self.isEnabled = entitled ? storedEnabled : false
        if !entitled {
            self.accountStatusText = "当前安装包未包含 iCloud CloudKit 权限"
        }
        if let ts = defaults.object(forKey: Keys.lastSyncAt) as? Double, ts > 0 {
            self.lastSyncAt = Date(timeIntervalSince1970: ts)
        }
        self.lastSyncedCount = defaults.integer(forKey: Keys.lastSyncedCount)
    }

    /// Checks whether iCloud private database is available in the current signing environment.
    /// Never invokes `CKContainer.default()` unless `hasCloudKitEntitlement` is verified true.
    func refreshAccountStatus() async {
        guard hasCloudKitEntitlement else {
            isAccountAvailable = false
            accountStatusText = "当前安装包未包含 iCloud CloudKit 权限"
            return
        }
        guard FileManager.default.ubiquityIdentityToken != nil else {
            isAccountAvailable = false
            accountStatusText = "设备未登录 iCloud 或未开启云盘权限"
            return
        }
        do {
            let status = try await CKContainer.default().accountStatus()
            switch status {
            case .available:
                isAccountAvailable = true
                accountStatusText = "iCloud 已连接"
            case .noAccount:
                isAccountAvailable = false
                accountStatusText = "未登录 Apple 账户"
            case .restricted:
                isAccountAvailable = false
                accountStatusText = "iCloud 访问受限"
            case .temporarilyUnavailable:
                isAccountAvailable = false
                accountStatusText = "iCloud 暂时不可用"
            case .couldNotDetermine:
                isAccountAvailable = false
                accountStatusText = "无法确认 iCloud 状态"
            @unknown default:
                isAccountAvailable = false
                accountStatusText = "未知状态"
            }
        } catch {
            isAccountAvailable = false
            accountStatusText = "iCloud 不可用（\(error.localizedDescription)）"
            AppDiagnosticLog.shared.warn(.sync, accountStatusText)
        }
    }

    /// Deterministic record ID derived from normalized book title + author (+ non-novel media category)
    /// so two devices holding the same book merge progress without colliding across audiobook/manga/video adaptations.
    nonisolated static func deterministicRecordName(
        title: String,
        author: String,
        mediaCategory: BookMediaCategory = .novel
    ) -> String {
        let baseKey = "\(title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(author.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
        let key = mediaCategory == .novel ? baseKey : "\(baseKey)|\(mediaCategory.rawValue)"
        let digest = SHA256.hash(data: Data(key.utf8))
        return "book_" + digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static let maxModifyBatchSize = 350

    nonisolated static func chunkedBatches<T>(_ items: [T], size: Int = maxModifyBatchSize) -> [[T]] {
        let step = max(1, size)
        guard !items.isEmpty else { return [] }
        return stride(from: 0, to: items.count, by: step).map { start in
            Array(items[start..<min(start + step, items.count)])
        }
    }

    /// Bidirectional incremental sync: pulls newer remote progress into local SwiftData books,
    /// and pushes locally newer progress to iCloud Private Database.
    func syncNow(modelContext: ModelContext) async {
        guard !isSyncing else { return }
        guard hasCloudKitEntitlement else {
            isAccountAvailable = false
            accountStatusText = "当前安装包未包含 iCloud CloudKit 权限"
            lastMessage = "自签或未签名安装包不支持 CloudKit，请改用 WebDAV 云备份。"
            AppDiagnosticLog.shared.warn(.sync, "iCloud 同步跳过：当前签名缺少 CloudKit Entitlement")
            return
        }

        isSyncing = true
        defer { isSyncing = false }

        await refreshAccountStatus()
        guard isAccountAvailable else {
            lastMessage = accountStatusText
            AppDiagnosticLog.shared.warn(.sync, "iCloud 同步跳过：\(accountStatusText)")
            return
        }

        let db = CKContainer.default().privateCloudDatabase
        let descriptor = FetchDescriptor<Book>()
        let initialBooks = ((try? modelContext.fetch(descriptor)) ?? []).filter(\.isInBookshelf)
        guard !initialBooks.isEmpty else {
            lastMessage = "书架暂无藏书需要同步"
            return
        }

        // 1. Fetch all existing remote records in private DB with cursor pagination
        var remoteByName: [String: CKRecord] = [:]
        do {
            let query = CKQuery(recordType: Self.recordType, predicate: NSPredicate(value: true))
            var (matchResults, cursor) = try await db.records(matching: query, resultsLimit: 200)
            while true {
                for (recordID, result) in matchResults {
                    if case .success(let record) = result {
                        remoteByName[recordID.recordName] = record
                    }
                }
                guard let nextCursor = cursor else { break }
                (matchResults, cursor) = try await db.records(continuingMatchFrom: nextCursor, resultsLimit: 200)
            }
        } catch let ckError as CKError where ckError.code == .unknownItem {
            // First-time sync before record type exists in CloudKit is expected.
        } catch {
            lastMessage = "拉取云端记录失败：\(error.localizedDescription)"
            AppDiagnosticLog.shared.error(.sync, "iCloud \(lastMessage)")
            return
        }

        // Re-fetch live books after suspension points so concurrent deletions or active reader progress are respected
        let localBooks = ((try? modelContext.fetch(descriptor)) ?? []).filter(\.isInBookshelf)
        var localByRecordName: [String: Book] = [:]
        for book in localBooks {
            let recName = Self.deterministicRecordName(
                title: book.title,
                author: book.author,
                mediaCategory: book.resolvedMediaCategory
            )
            if let existing = localByRecordName[recName], existing.lastReadAt >= book.lastReadAt {
                continue
            }
            localByRecordName[recName] = book
        }

        // 2. Reconcile last-write-wins by `lastReadAt`
        var recordsToSave: [CKRecord] = []
        var pulledCount = 0

        for (recName, book) in localByRecordName {
            if let remote = remoteByName[recName] {
                let remoteDate = (remote["lastReadAt"] as? Date) ?? .distantPast
                if remoteDate > book.lastReadAt.addingTimeInterval(2) {
                    if let chIdx = remote["currentChapterIndex"] as? Int {
                        book.currentChapterIndex = max(0, chIdx)
                    }
                    if let offset = remote["currentCharOffset"] as? Int {
                        book.currentCharOffset = max(0, offset)
                    }
                    if let audioSec = remote["audioResumeSeconds"] as? Int {
                        book.audioResumeSeconds = max(0, audioSec)
                    } else if let audioSecDouble = remote["audioResumeSeconds"] as? Double {
                        book.audioResumeSeconds = max(0, Int(audioSecDouble))
                    }
                    if let group = remote["shelfGroup"] as? String {
                        book.shelfGroup = group
                    }
                    if let pinned = remote["isPinned"] as? Int64 {
                        book.isPinned = (pinned != 0)
                    }
                    if let statusRaw = remote["readingStatusRaw"] as? String, !statusRaw.isEmpty {
                        book.readingStatusRaw = statusRaw
                    }
                    book.lastReadAt = remoteDate
                    pulledCount += 1
                } else if book.lastReadAt > remoteDate.addingTimeInterval(2) {
                    populate(record: remote, from: book)
                    recordsToSave.append(remote)
                }
            } else {
                let recordID = CKRecord.ID(recordName: recName)
                let record = CKRecord(recordType: Self.recordType, recordID: recordID)
                populate(record: record, from: book)
                recordsToSave.append(record)
            }
        }

        if pulledCount > 0 {
            do {
                try modelContext.save()
            } catch {
                lastMessage = "保存云端进度到本地失败：\(error.localizedDescription)"
                AppDiagnosticLog.shared.error(.sync, "iCloud \(lastMessage)")
                return
            }
        }

        var pushedCount = 0
        var failedCount = 0
        if !recordsToSave.isEmpty {
            do {
                for batch in Self.chunkedBatches(recordsToSave) {
                    let (saveResults, _) = try await db.modifyRecords(saving: batch, deleting: [], savePolicy: .changedKeys)
                    for res in saveResults.values {
                        if case .success = res {
                            pushedCount += 1
                        } else {
                            failedCount += 1
                        }
                    }
                }
            } catch {
                lastMessage = "上传同步失败：\(error.localizedDescription)"
                AppDiagnosticLog.shared.error(.sync, "iCloud \(lastMessage)")
                return
            }
        }

        let now = Date()
        lastSyncAt = now
        lastSyncedCount = localBooks.count
        defaults.set(now.timeIntervalSince1970, forKey: Keys.lastSyncAt)
        defaults.set(localBooks.count, forKey: Keys.lastSyncedCount)
        if failedCount > 0 {
            lastMessage = "同步部分完成：拉取 \(pulledCount) 本，上传 \(pushedCount) 本，\(failedCount) 本冲突未写入"
        } else {
            lastMessage = "同步完成：拉取更新 \(pulledCount) 本，上传 \(pushedCount) 本"
        }
        AppDiagnosticLog.shared.info(.sync, "iCloud \(lastMessage)（共检查 \(localBooks.count) 本）")
    }

    private func populate(record: CKRecord, from book: Book) {
        record["title"] = book.title as CKRecordValue
        record["author"] = book.author as CKRecordValue
        record["currentChapterIndex"] = book.currentChapterIndex as CKRecordValue
        record["currentCharOffset"] = book.currentCharOffset as CKRecordValue
        record["audioResumeSeconds"] = book.audioResumeSeconds as CKRecordValue
        record["shelfGroup"] = book.shelfGroup as CKRecordValue
        record["isPinned"] = Int64(book.isPinned ? 1 : 0) as CKRecordValue
        record["readingStatusRaw"] = book.readingStatus.rawValue as CKRecordValue
        record["lastReadAt"] = book.lastReadAt as CKRecordValue
    }

    // MARK: - Runtime Entitlement Verification (Fail-Closed)

    /// Inspects the running binary's embedded code-signature entitlements (and `embedded.mobileprovision` fallback)
    /// to confirm both `com.apple.developer.icloud-services` (CloudKit) and `com.apple.developer.icloud-container-identifiers`
    /// are present. Prevents uncaught `CKException` crashes on unsigned or sideloaded builds.
    nonisolated static func detectCloudKitEntitlement() -> Bool {
        if let entitlements = readEntitlementsFromExecutable() {
            return entitlementsSupportCloudKit(entitlements)
        }
        if let entitlements = readEntitlementsFromMobileProvision() {
            return entitlementsSupportCloudKit(entitlements)
        }
        return false
    }

    nonisolated static func entitlementsSupportCloudKit(_ entitlements: [String: Any]) -> Bool {
        let services = entitlements["com.apple.developer.icloud-services"] as? [String] ?? []
        let hasCloudKitService = services.contains { $0.localizedCaseInsensitiveContains("CloudKit") }
        let containers = entitlements["com.apple.developer.icloud-container-identifiers"] as? [String] ?? []
        let hasValidContainer = containers.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return hasCloudKitService && hasValidContainer
    }

    private nonisolated static func readEntitlementsFromExecutable() -> [String: Any]? {
        guard let execURL = Bundle.main.executableURL,
              let handle = try? FileHandle(forReadingFrom: execURL) else {
            return nil
        }
        defer { try? handle.close() }

        guard let headerData = try? handle.read(upToCount: 32),
              headerData.count == 32 else {
            return nil
        }
        let magic = readUInt32LE(headerData, at: 0)
        // MH_MAGIC_64 = 0xfeedfacf
        guard magic == 0xfeed_facf else { return nil }
        let ncmds = Int(readUInt32LE(headerData, at: 16))
        let sizeofcmds = Int(readUInt32LE(headerData, at: 20))
        guard ncmds > 0, sizeofcmds > 0, sizeofcmds < 2_000_000 else { return nil }

        guard let cmdsData = try? handle.read(upToCount: sizeofcmds),
              cmdsData.count == sizeofcmds else {
            return nil
        }

        var cursor = 0
        var sigOffset: UInt32 = 0
        var sigSize: UInt32 = 0
        for _ in 0..<ncmds {
            guard cursor + 8 <= cmdsData.count else { break }
            let cmd = readUInt32LE(cmdsData, at: cursor)
            let cmdSize = Int(readUInt32LE(cmdsData, at: cursor + 4))
            guard cmdSize >= 8, cursor + cmdSize <= cmdsData.count else { break }
            // LC_CODE_SIGNATURE = 0x1d
            if cmd == 0x1d, cmdSize >= 16 {
                sigOffset = readUInt32LE(cmdsData, at: cursor + 8)
                sigSize = readUInt32LE(cmdsData, at: cursor + 12)
                break
            }
            cursor += cmdSize
        }

        guard sigOffset > 0, sigSize >= 12, sigSize < 16_000_000 else { return nil }
        do {
            try handle.seek(toOffset: UInt64(sigOffset))
            guard let sigData = try handle.read(upToCount: Int(sigSize)),
                  sigData.count >= 12 else {
                return nil
            }
            // CSMAGIC_EMBEDDED_SIGNATURE = 0xfade0cc0 (Big-Endian)
            guard readUInt32BE(sigData, at: 0) == 0xfade_0cc0 else { return nil }
            let count = Int(readUInt32BE(sigData, at: 8))
            guard count > 0, count < 256, 12 + count * 8 <= sigData.count else { return nil }

            for i in 0..<count {
                let entryOffset = 12 + i * 8
                let blobOffset = Int(readUInt32BE(sigData, at: entryOffset + 4))
                guard blobOffset >= 0, blobOffset + 8 <= sigData.count else { continue }
                let blobMagic = readUInt32BE(sigData, at: blobOffset)
                let blobLength = Int(readUInt32BE(sigData, at: blobOffset + 4))
                // CSMAGIC_EMBEDDED_ENTITLEMENTS = 0xfade7171
                if blobMagic == 0xfade_7171, blobLength > 8, blobOffset + blobLength <= sigData.count {
                    let plistData = sigData.subdata(in: (blobOffset + 8)..<(blobOffset + blobLength))
                    if let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] {
                        return plist
                    }
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    private nonisolated static func readEntitlementsFromMobileProvision() -> [String: Any]? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let raw = try? Data(contentsOf: url),
              let startRange = raw.range(of: Data("<plist".utf8)),
              let endRange = raw.range(of: Data("</plist>".utf8), in: startRange.lowerBound..<raw.endIndex) else {
            return nil
        }
        let plistData = raw.subdata(in: startRange.lowerBound..<endRange.upperBound)
        guard let root = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let entitlements = root["Entitlements"] as? [String: Any] else {
            return nil
        }
        return entitlements
    }

    private nonisolated static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    private nonisolated static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset]) << 24
        let b1 = UInt32(data[offset + 1]) << 16
        let b2 = UInt32(data[offset + 2]) << 8
        let b3 = UInt32(data[offset + 3])
        return b0 | b1 | b2 | b3
    }
}
