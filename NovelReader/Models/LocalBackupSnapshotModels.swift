import CryptoKit
import Foundation
import Observation
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation

extension UTType {
    static let guanyeBackup = UTType(exportedAs: "com.novelreader.guanyebackup", conformingTo: .archive)
}

/// Streams an existing `.guanyebackup` archive on disk directly to iOS Files app via `.fileExporter`
/// without loading multi-megabyte archives into RAM.
struct LocalBackupFileDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.guanyeBackup, .zip, .data] }

    let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    init(configuration: ReadConfiguration) throws {
        throw LocalBackupError.invalidArchive("仅支持导出备份文件")
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: fileURL, options: [])
    }
}

// MARK: - Snapshot Models

struct BackupSnapshotManifest: Codable, Sendable, Equatable {
    static let currentSchemaVersion = 2

    let schemaVersion: Int
    let deviceName: String
    let createdAt: Date
    let label: String
    let isEncrypted: Bool
    let moduleCounts: [String: Int]
    let sha256Checksums: [String: String]
    var includedScope: WebDAVBackupScope? = nil
}

struct BackupBookProgressRecord: Codable, Sendable, Equatable {
    let id: UUID
    let title: String
    let author: String
    let currentChapterIndex: Int
    let currentCharOffset: Int
    let audioResumeSeconds: Int
    let readingStatusRaw: String
    let shelfGroup: String
    let isPinned: Bool
    let fattenTargetChapters: Int?
    let lastReadAt: Date
}

struct BackupBookmarkRecord: Codable, Sendable, Equatable {
    let id: UUID
    let bookID: UUID
    let chapterIndex: Int
    let chapterTitle: String
    let charOffset: Int
    let excerpt: String
    let note: String
    let createdAt: Date
}

struct BackupReplaceRuleRecord: Codable, Sendable, Equatable {
    let id: UUID
    let name: String
    let pattern: String
    let replacement: String
    let isRegex: Bool
    let isEnabled: Bool
    let scope: String
}

struct BackupBooksProgressPayload: Codable, Sendable, Equatable {
    let books: [BackupBookProgressRecord]
    let bookmarks: [BackupBookmarkRecord]
    let reviewMeta: [String: BookReviewMeta]
}

struct BackupReaderSettingsPayload: Codable, Sendable, Equatable {
    let fontSize: Double
    let lineSpacing: Double
    let paragraphSpacing: Double
    let verticalWritingEnabled: Bool
    let verticalWritingStandardTapDirection: Bool
    let chapterPreloadCount: Int
    let shelfLayoutModeRaw: String
}

struct BackupThemeIndexEntry: Codable, Sendable, Equatable {
    let id: String
    let name: String
    let baseSkinRaw: String
}

struct LocalBackupFileInfo: Identifiable, Sendable, Equatable {
    let id: String
    let url: URL
    let fileName: String
    let fileSizeBytes: Int64
    let createdAt: Date
    let isEncrypted: Bool
}

struct BackupRestoreDiffPreview: Sendable, Equatable {
    let fileURL: URL
    let manifest: BackupSnapshotManifest
    let booksToRestore: Int
    let bookmarksToRestore: Int
    let templatesToRestore: Int
    let replaceRulesToRestore: Int
    let highlightRulesToRestore: Int
    var bookSourcesToRestore: Int = 0
    var notesToRestore: Int = 0
    var readingSessionsToRestore: Int = 0
    var themesToRestore: Int = 0
    var localBooksToRestore: Int = 0
    var hasFullPayload: Bool = false

    var summaryText: String {
        var parts: [String] = []
        if booksToRestore > 0 || !hasFullPayload { parts.append("\(booksToRestore) 本书进度") }
        if bookmarksToRestore > 0 { parts.append("\(bookmarksToRestore) 条书签") }
        if bookSourcesToRestore > 0 { parts.append("\(bookSourcesToRestore) 条书源") }
        if replaceRulesToRestore > 0 { parts.append("\(replaceRulesToRestore) 条净化规则") }
        if notesToRestore > 0 { parts.append("\(notesToRestore) 条批注笔记") }
        if readingSessionsToRestore > 0 { parts.append("\(readingSessionsToRestore) 条阅读记录") }
        if themesToRestore > 0 { parts.append("\(themesToRestore) 套自定义主题") }
        if templatesToRestore > 0 { parts.append("\(templatesToRestore) 个模板") }
        if localBooksToRestore > 0 { parts.append("\(localBooksToRestore) 本本地书原文件") }
        if parts.isEmpty { return "将恢复应用偏好与扩展配置" }
        return "将恢复 " + parts.joined(separator: "、")
    }
}

struct BackupRestoreSummary: Sendable, Equatable {
    let safetyPointURL: URL?
    let restoredBooksCount: Int
    let restoredBookmarksCount: Int
    let restoredReplaceRulesCount: Int
    var restoredBookSourcesCount: Int = 0
    var restoredNotesCount: Int = 0
    var restoredSessionsCount: Int = 0
    var restoredThemesCount: Int = 0
    var restoredLocalBooksCount: Int = 0
    var localBooksRequiringImport: [String] = []

    var formattedMessage: String {
        var parts: [String] = []
        if restoredBooksCount > 0 { parts.append("\(restoredBooksCount) 本书进度") }
        if restoredLocalBooksCount > 0 { parts.append("\(restoredLocalBooksCount) 本本地书原文件") }
        if restoredBookmarksCount > 0 { parts.append("\(restoredBookmarksCount) 条书签") }
        if restoredBookSourcesCount > 0 { parts.append("\(restoredBookSourcesCount) 条书源") }
        if restoredReplaceRulesCount > 0 { parts.append("\(restoredReplaceRulesCount) 条净化规则") }
        if restoredNotesCount > 0 { parts.append("\(restoredNotesCount) 条批注") }
        if restoredSessionsCount > 0 { parts.append("\(restoredSessionsCount) 条阅读记录") }
        if restoredThemesCount > 0 { parts.append("\(restoredThemesCount) 套自定义主题") }
        let safetySuffix = safetyPointURL != nil ? "，并自动保存了安全点快照。" : "。"
        var msg = parts.isEmpty
            ? "恢复完成：已同步配置与扩展档案\(safetySuffix)"
            : "恢复完成：已同步 \(parts.joined(separator: "、"))\(safetySuffix)"
        if !localBooksRequiringImport.isEmpty {
            msg += " 以下本地书未附带原文件，需手动导入：\(localBooksRequiringImport.joined(separator: "、"))。"
        }
        return msg
    }
}

struct FullLocalBackupResult: Sendable, Equatable {
    let fileURL: URL
    let fileSizeBytes: Int64
    let includedLocalBooksCount: Int
    let skippedOversizedLocalBookTitles: [String]
    var mirroredToAuthorizedFolder: Bool = false
    var mirrorErrorMessage: String? = nil
}

enum LocalBackupError: LocalizedError {
    case invalidArchive(String)
    case checksumMismatch(String)
    case passwordRequired
    case wrongPasswordOrCorrupted
    case encryptionFailed

    var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail): return "备份文件格式无效：\(detail)"
        case .checksumMismatch(let file): return "备份校验失败：\(file) SHA-256 不匹配"
        case .passwordRequired: return "该时光机快照已加密，请输入备份口令"
        case .wrongPasswordOrCorrupted: return "口令错误或加密备份已损坏"
        case .encryptionFailed: return "备份加密失败"
        }
    }
}

// MARK: - AES-GCM Envelope Helper (CryptoKit)

enum LocalBackupCrypto {
    /// 8-byte magic header distinguishing AES-GCM encrypted `.guanyebackup` files from plain ZIPs.
    static let magicHeader = Data("GYBKENC1".utf8)
    private static let saltLength = 16
    private static let nonceLength = 12
    private static let tagLength = 16

    static func isEncryptedEnvelope(_ data: Data) -> Bool {
        data.count > magicHeader.count + saltLength && data.prefix(magicHeader.count) == magicHeader
    }

    static func encrypt(_ plaintext: Data, password: String) throws -> Data {
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LocalBackupError.passwordRequired
        }
        let salt = makeRandomSalt()
        let key = deriveKey(password: trimmed, salt: salt)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        let nonceData = Data(sealed.nonce)
        guard nonceData.count == nonceLength, sealed.tag.count == tagLength else {
            throw LocalBackupError.encryptionFailed
        }
        var output = Data()
        output.reserveCapacity(magicHeader.count + salt.count + nonceData.count + sealed.ciphertext.count + sealed.tag.count)
        output.append(magicHeader)
        output.append(salt)
        output.append(nonceData)
        output.append(sealed.ciphertext)
        output.append(sealed.tag)
        return output
    }

    /// Memory-maps `sourceURL` and writes `GYBKENC1` (`magicHeader + 16-byte salt + 12-byte nonce + ciphertext + 16-byte tag`)
    /// sequentially via `FileHandle` without allocating `sealed.combined` or a duplicate concatenated archive buffer.
    @discardableResult
    static func encryptFile(at sourceURL: URL, to destinationURL: URL, password: String) throws -> Int64 {
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LocalBackupError.passwordRequired
        }
        let plaintext = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
        let salt = makeRandomSalt()
        let key = deriveKey(password: trimmed, salt: salt)
        let sealed = try AES.GCM.seal(plaintext, using: key)
        let nonceData = Data(sealed.nonce)
        guard nonceData.count == nonceLength, sealed.tag.count == tagLength else {
            throw LocalBackupError.encryptionFailed
        }

        let fm = FileManager.default
        let parentDir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        let tempOutURL = parentDir.appendingPathComponent(".gybkenc_\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tempOutURL) }

        guard fm.createFile(atPath: tempOutURL.path, contents: nil) else {
            throw LocalBackupError.encryptionFailed
        }
        do {
            let handle = try FileHandle(forWritingTo: tempOutURL)
            defer { try? handle.close() }
            try handle.write(contentsOf: magicHeader)
            try handle.write(contentsOf: salt)
            try handle.write(contentsOf: nonceData)
            try handle.write(contentsOf: sealed.ciphertext)
            try handle.write(contentsOf: sealed.tag)
            try handle.close()
        }
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.moveItem(at: tempOutURL, to: destinationURL)
        return Int64(magicHeader.count + salt.count + nonceData.count + sealed.ciphertext.count + sealed.tag.count)
    }

    static func decrypt(_ envelope: Data, password: String) throws -> Data {
        guard isEncryptedEnvelope(envelope) else {
            return envelope
        }
        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw LocalBackupError.passwordRequired
        }
        let minimumEnvelopeBytes = magicHeader.count + saltLength + nonceLength + tagLength
        guard envelope.count >= minimumEnvelopeBytes else {
            throw LocalBackupError.wrongPasswordOrCorrupted
        }
        let base = envelope.startIndex
        let saltStart = base + magicHeader.count
        let saltEnd = saltStart + saltLength
        let nonceEnd = saltEnd + nonceLength
        let tagStart = envelope.endIndex - tagLength

        let saltSlice = envelope[saltStart..<saltEnd]
        let nonceSlice = envelope[saltEnd..<nonceEnd]
        let ciphertextSlice = envelope[nonceEnd..<tagStart]
        let tagSlice = envelope[tagStart..<envelope.endIndex]

        let key = deriveKey(password: trimmed, salt: Data(saltSlice))
        do {
            let box = try AES.GCM.SealedBox(
                nonce: try AES.GCM.Nonce(data: nonceSlice),
                ciphertext: ciphertextSlice,
                tag: tagSlice
            )
            return try AES.GCM.open(box, using: key)
        } catch {
            throw LocalBackupError.wrongPasswordOrCorrupted
        }
    }

    static func decryptFile(at sourceURL: URL, to destinationURL: URL, password: String) throws {
        let mapped = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
        let plaintext = try decrypt(mapped, password: password)
        try plaintext.write(to: destinationURL, options: .atomic)
    }

    private static func makeRandomSalt() -> Data {
        var saltBytes = [UInt8](repeating: 0, count: saltLength)
        for i in 0..<saltLength {
            saltBytes[i] = UInt8.random(in: 0...255)
        }
        return Data(saltBytes)
    }

    private static func deriveKey(password: String, salt: Data) -> SymmetricKey {
        // Multi-round SHA-256 stretching (lightweight & deterministic on all Apple platforms).
        var material = Data(password.utf8)
        material.append(salt)
        var digest = Data(SHA256.hash(data: material))
        for _ in 0..<10_000 {
            var next = Data()
            next.reserveCapacity(digest.count + salt.count)
            next.append(digest)
            next.append(salt)
            digest = Data(SHA256.hash(data: next))
        }
        return SymmetricKey(data: digest)
    }

    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
