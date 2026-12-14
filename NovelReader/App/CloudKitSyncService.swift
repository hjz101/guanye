import CloudKit
import CryptoKit
import Foundation
import Observation
import SwiftData

/// Incremental iCloud (CloudKit Private Database) sync for bookshelf reading progress,
/// shelf groups, pinned flags, and reading status.
/// Safely checks iCloud account availability at runtime so sideloaded / unsigned builds
/// degrade gracefully without crashing.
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

    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.enabled) }
    }
    private(set) var isSyncing = false
    private(set) var accountStatusText = "未检测"
    private(set) var isAccountAvailable = false
    private(set) var lastSyncAt: Date?
    private(set) var lastSyncedCount: Int
    private(set) var lastMessage: String = ""

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isEnabled = defaults.object(forKey: Keys.enabled) as? Bool ?? false
        if let ts = defaults.object(forKey: Keys.lastSyncAt) as? Double, ts > 0 {
            self.lastSyncAt = Date(timeIntervalSince1970: ts)
        }
        self.lastSyncedCount = defaults.integer(forKey: Keys.lastSyncedCount)
    }

    /// Checks whether iCloud private database is available in the current signing environment.
    func refreshAccountStatus() async {
        // Unsigned builds without iCloud entitlements may lack ubiquityIdentityToken.
        guard FileManager.default.ubiquityIdentityToken != nil else {
            isAccountAvailable = false
            accountStatusText = "当前签名环境未开启 iCloud 权限或未登录"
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
        }
    }

    /// Deterministic record ID derived from normalized book title + author so two devices
    /// holding the same book merge progress even when their local SwiftData UUIDs differ.
    nonisolated static func deterministicRecordName(title: String, author: String) -> String {
        let key = "\(title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(author.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
        let digest = SHA256.hash(data: Data(key.utf8))
        return "book_" + digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Bidirectional incremental sync: pulls newer remote progress into local SwiftData books,
    /// and pushes locally newer progress to iCloud Private Database.
    func syncNow(modelContext: ModelContext) async {
        guard !isSyncing else { return }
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
        let localBooks = ((try? modelContext.fetch(descriptor)) ?? []).filter(\.isInBookshelf)
        guard !localBooks.isEmpty else {
            lastMessage = "书架暂无藏书需要同步"
            return
        }

        var localByRecordName: [String: Book] = [:]
        for book in localBooks {
            let recName = Self.deterministicRecordName(title: book.title, author: book.author)
            localByRecordName[recName] = book
        }

        // 1. Fetch existing remote records in private DB
        var remoteByName: [String: CKRecord] = [:]
        do {
            let query = CKQuery(recordType: Self.recordType, predicate: NSPredicate(value: true))
            let (matchResults, _) = try await db.records(matching: query, resultsLimit: 200)
            for (recordID, result) in matchResults {
                if case .success(let record) = result {
                    remoteByName[recordID.recordName] = record
                }
            }
        } catch {
            // First-time sync before schema exists in CloudKit Development/Production is fine.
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
                    if let group = remote["shelfGroup"] as? String {
                        book.shelfGroup = group
                    }
                    if let pinned = remote["isPinned"] as? Int64 {
                        book.isPinned = (pinned != 0)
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
            try? modelContext.save()
        }

        var pushedCount = 0
        if !recordsToSave.isEmpty {
            do {
                let (saveResults, _) = try await db.modifyRecords(saving: recordsToSave, deleting: [], savePolicy: .changedKeys)
                pushedCount = saveResults.values.reduce(0) { acc, res in
                    if case .success = res { return acc + 1 }
                    return acc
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
        lastMessage = "同步完成：拉取更新 \(pulledCount) 本，上传 \(pushedCount) 本"
        AppDiagnosticLog.shared.info(.sync, "iCloud \(lastMessage)（共检查 \(localBooks.count) 本）")
    }

    private func populate(record: CKRecord, from book: Book) {
        record["title"] = book.title as CKRecordValue
        record["author"] = book.author as CKRecordValue
        record["currentChapterIndex"] = book.currentChapterIndex as CKRecordValue
        record["currentCharOffset"] = book.currentCharOffset as CKRecordValue
        record["shelfGroup"] = book.shelfGroup as CKRecordValue
        record["isPinned"] = Int64(book.isPinned ? 1 : 0) as CKRecordValue
        record["lastReadAt"] = book.lastReadAt as CKRecordValue
    }
}
