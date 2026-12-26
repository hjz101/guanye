import Foundation
import MultipeerConnectivity
import Observation
import SwiftData
import UIKit

private final class SendableInvitationHandlerBox: @unchecked Sendable {
    let call: (Bool, MCSession?) -> Void
    init(_ handler: @escaping (Bool, MCSession?) -> Void) {
        self.call = handler
    }
}

private struct SendablePeerBox: @unchecked Sendable {
    let peerID: MCPeerID
    let displayName: String
    let peerKey: String
    init(_ peerID: MCPeerID) {
        self.peerID = peerID
        self.displayName = peerID.displayName
        self.peerKey = "\(peerID.displayName)#\(peerID.hash)"
    }
}

private struct PendingOutgoingTransfer {
    let peerID: MCPeerID
    let peerKey: String
    let url: URL
    let safeName: String
}

/// Metadata envelope sent alongside a MultipeerConnectivity file transfer.
struct NearbyTransferEnvelope: Codable, Sendable, Equatable {
    let fileName: String
    let byteCount: Int
    let kind: String
    let senderName: String
    let sentAt: Date

    init(
        fileName: String,
        byteCount: Int,
        kind: String = "file",
        senderName: String,
        sentAt: Date = .now
    ) {
        self.fileName = fileName
        self.byteCount = byteCount
        self.kind = kind
        self.senderName = senderName
        self.sentAt = sentAt
    }
}

enum NearbyTransferError: LocalizedError, Equatable, Sendable {
    case fileTooLarge(actualBytes: Int, maxBytes: Int)
    case emptyPayload
    case invalidEnvelope
    case peerNotConnected
    case fileNotReadable

    var errorDescription: String? {
        switch self {
        case .fileTooLarge(let actual, let max):
            return "文件大小 \(actual / (1024 * 1024)) MB 超过单次上限（\(max / (1024 * 1024)) MB）"
        case .emptyPayload:
            return "待发送文件为空"
        case .invalidEnvelope:
            return "无法解析近场传输元数据"
        case .peerNotConnected:
            return "目标设备尚未建立加密连接"
        case .fileNotReadable:
            return "无法读取待发送文件"
        }
    }
}

/// Pure security & codec helpers for MultipeerConnectivity transfers.
enum NearbyTransferSecurity {
    /// Bonjour service type (`_guanye-share._tcp`).
    nonisolated static let serviceType = "guanye-share"
    /// Hard 50 MB upper bound per transfer.
    nonisolated static let maxTransferBytes = 50 * 1024 * 1024

    /// Strips path separators, traversal segments (`..`), control characters, and leading dots.
    nonisolated static func sanitizeFileName(_ raw: String) -> String {
        let lastComponent = raw
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .last
            .map(String.init) ?? ""

        let filteredScalars = lastComponent.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar)
                && scalar != "/"
                && scalar != "\\"
                && scalar != ":"
        }
        var cleaned = String(String.UnicodeScalarView(filteredScalars))
            .replacingOccurrences(of: "..", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }

        if cleaned.isEmpty {
            return "received_item.dat"
        }
        if cleaned.count > 120 {
            let ext = (cleaned as NSString).pathExtension
            let stem = String(cleaned.prefix(max(1, 110 - ext.count)))
            return ext.isEmpty ? stem : "\(stem).\(ext)"
        }
        return cleaned
    }

    nonisolated static func validateTransferSize(_ byteCount: Int) throws {
        guard byteCount > 0 else { throw NearbyTransferError.emptyPayload }
        guard byteCount <= maxTransferBytes else {
            throw NearbyTransferError.fileTooLarge(actualBytes: byteCount, maxBytes: maxTransferBytes)
        }
    }

    nonisolated static func encodeEnvelope(_ envelope: NearbyTransferEnvelope) throws -> Data {
        try JSONEncoder().encode(envelope)
    }

    nonisolated static func decodeEnvelope(_ data: Data) throws -> NearbyTransferEnvelope {
        guard let decoded = try? JSONDecoder().decode(NearbyTransferEnvelope.self, from: data) else {
            throw NearbyTransferError.invalidEnvelope
        }
        return decoded
    }
}

struct NearbyDiscoveredPeer: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let isConnected: Bool
}

struct PendingIncomingOffer: Identifiable, Sendable {
    let id = UUID()
    let senderName: String
    let envelope: NearbyTransferEnvelope
    let safeFileName: String
}

/// Zero-server local peer-to-peer transfer service built on Apple `MultipeerConnectivity`
/// with mandatory `.required` encryption and explicit receiver confirmation.
@Observable
@MainActor
final class NearbyPeerTransferService: NSObject {
    static let shared = NearbyPeerTransferService()

    private(set) var isDiscoverable = false
    private(set) var isBrowsing = false
    private(set) var discoveredPeers: [NearbyDiscoveredPeer] = []
    private(set) var statusMessage: String = "未开启近场快传"
    private(set) var lastReceivedFileURL: URL?
    var pendingOffer: PendingIncomingOffer?

    private var localPeerID: MCPeerID?
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var peerMap: [String: MCPeerID] = [:]
    private struct ApprovedTransferExpectation: Sendable {
        let safeFileName: String
        let byteCount: Int
    }

    private var pendingInvitationHandler: SendableInvitationHandlerBox?
    private var pendingInSessionPeer: MCPeerID?
    private var pendingOfferPeerKey: String?
    private var pendingOutgoingByPeerKey: [String: PendingOutgoingTransfer] = [:]
    private var approvedIncomingByPeerKey: [String: ApprovedTransferExpectation] = [:]

    func startSession(displayName: String = UIDevice.current.name) {
        stopSession()
        let peerID = MCPeerID(displayName: String(displayName.prefix(48)))
        let mcSession = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        mcSession.delegate = self

        let mcAdvertiser = MCNearbyServiceAdvertiser(
            peer: peerID,
            discoveryInfo: ["app": "guanye"],
            serviceType: NearbyTransferSecurity.serviceType
        )
        mcAdvertiser.delegate = self
        mcAdvertiser.startAdvertisingPeer()

        let mcBrowser = MCNearbyServiceBrowser(
            peer: peerID,
            serviceType: NearbyTransferSecurity.serviceType
        )
        mcBrowser.delegate = self
        mcBrowser.startBrowsingForPeers()

        localPeerID = peerID
        session = mcSession
        advertiser = mcAdvertiser
        browser = mcBrowser
        isDiscoverable = true
        isBrowsing = true
        statusMessage = "已开启加密近场发现，等待附近观页设备…"
    }

    func stopSession() {
        pendingInvitationHandler?.call(false, nil)
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        advertiser = nil
        browser = nil
        session = nil
        peerMap.removeAll()
        discoveredPeers = []
        pendingOffer = nil
        pendingInvitationHandler = nil
        pendingInSessionPeer = nil
        pendingOfferPeerKey = nil
        pendingOutgoingByPeerKey.removeAll()
        approvedIncomingByPeerKey.removeAll()
        isDiscoverable = false
        isBrowsing = false
        statusMessage = "已关闭近场快传"
    }

    func sendFile(at url: URL, to peerIDKey: String) throws {
        guard let session, let targetPeer = peerMap[peerIDKey] else {
            throw NearbyTransferError.peerNotConnected
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        try NearbyTransferSecurity.validateTransferSize(size)

        let safeName = NearbyTransferSecurity.sanitizeFileName(url.lastPathComponent)
        let envelope = NearbyTransferEnvelope(
            fileName: safeName,
            byteCount: size,
            kind: url.pathExtension.lowercased(),
            senderName: localPeerID?.displayName ?? "观页设备"
        )
        let context = try NearbyTransferSecurity.encodeEnvelope(envelope)

        pendingOutgoingByPeerKey[peerIDKey] = PendingOutgoingTransfer(
            peerID: targetPeer,
            peerKey: peerIDKey,
            url: url,
            safeName: safeName
        )
        if !session.connectedPeers.contains(targetPeer) {
            browser?.invitePeer(targetPeer, to: session, withContext: context, timeout: 25)
            statusMessage = "已向「\(targetPeer.displayName)」发起加密传输请求…"
            return
        }

        let offerMsg: [String: String] = ["op": "offer", "contextBase64": context.base64EncodedString()]
        let msgData = try JSONSerialization.data(withJSONObject: offerMsg)
        try session.send(msgData, toPeers: [targetPeer], with: .reliable)
        statusMessage = "已向「\(targetPeer.displayName)」请求发送《\(safeName)》，等待对方确认…"
    }

    private func dispatchResource(url: URL, safeName: String, to targetPeer: MCPeerID, via session: MCSession) {
        statusMessage = "正在发送《\(safeName)》至「\(targetPeer.displayName)」…"
        Self.sendResource(at: url, withName: safeName, toPeer: targetPeer, via: session) { [weak self] errorMessage in
            Task { @MainActor in
                if let errorMessage {
                    self?.statusMessage = "发送失败：\(errorMessage)"
                } else {
                    self?.statusMessage = "已成功发送《\(safeName)》"
                }
            }
        }
    }

    /// Bridges `MCSession.sendResource` in a `nonisolated` context so MultipeerConnectivity's
    /// internal queue completion callback never triggers Swift 6 `@MainActor` SIGTRAPs.
    nonisolated private static func sendResource(
        at url: URL,
        withName safeName: String,
        toPeer targetPeer: MCPeerID,
        via session: MCSession,
        onComplete: @escaping @Sendable (String?) -> Void
    ) {
        session.sendResource(at: url, withName: safeName, toPeer: targetPeer) { error in
            onComplete(error?.localizedDescription)
        }
    }

    func acceptPendingOffer() {
        guard let session, let offer = pendingOffer else {
            pendingOffer = nil
            pendingOfferPeerKey = nil
            pendingInSessionPeer = nil
            return
        }
        let senderKey = pendingOfferPeerKey ?? ""
        let name = offer.safeFileName
        if !senderKey.isEmpty {
            approvedIncomingByPeerKey[senderKey] = ApprovedTransferExpectation(
                safeFileName: offer.safeFileName,
                byteCount: offer.envelope.byteCount
            )
        }
        let handler = pendingInvitationHandler
        let inSessionPeer = pendingInSessionPeer
        pendingInvitationHandler = nil
        pendingInSessionPeer = nil
        pendingOffer = nil
        pendingOfferPeerKey = nil
        if let handler {
            handler.call(true, session)
        } else if let inSessionPeer,
                  let ack = try? JSONSerialization.data(withJSONObject: ["op": "accept"]) {
            try? session.send(ack, toPeers: [inSessionPeer], with: .reliable)
        }
        statusMessage = "已同意接收《\(name)》，正在加密传输…"
    }

    func declinePendingOffer() {
        pendingInvitationHandler?.call(false, nil)
        if let session, let inSessionPeer = pendingInSessionPeer,
           let nack = try? JSONSerialization.data(withJSONObject: ["op": "decline"]) {
            try? session.send(nack, toPeers: [inSessionPeer], with: .reliable)
        }
        pendingInvitationHandler = nil
        pendingInSessionPeer = nil
        pendingOffer = nil
        pendingOfferPeerKey = nil
        statusMessage = "已拒绝该近场传输请求"
    }

    private func refreshDiscoveredList() {
        let connectedKeys = Set((session?.connectedPeers ?? []).map { "\($0.displayName)#\($0.hash)" })
        discoveredPeers = peerMap.map { key, peer in
            NearbyDiscoveredPeer(
                id: key,
                displayName: peer.displayName,
                isConnected: connectedKeys.contains(key)
            )
        }.sorted { $0.displayName < $1.displayName }
    }
}

extension NearbyPeerTransferService: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let peerBox = SendablePeerBox(peerID)
        Task { @MainActor in
            let key = peerBox.peerKey
            let name = peerBox.displayName
            self.peerMap[key] = peerBox.peerID
            self.refreshDiscoveredList()
            switch state {
            case .connected:
                self.statusMessage = "已与「\(name)」建立加密通道"
                if let queued = self.pendingOutgoingByPeerKey.removeValue(forKey: key),
                   let activeSession = self.session {
                    self.dispatchResource(url: queued.url, safeName: queued.safeName, to: queued.peerID, via: activeSession)
                }
            case .connecting:
                self.statusMessage = "正在连接「\(name)」…"
            case .notConnected:
                self.pendingOutgoingByPeerKey.removeValue(forKey: key)
                self.approvedIncomingByPeerKey.removeValue(forKey: key)
                self.statusMessage = "已断开与「\(name)」的连接"
            @unknown default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard data.count <= 16 * 1024,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let op = json["op"] else { return }
        let peerBox = SendablePeerBox(peerID)
        Task { @MainActor in
            let key = peerBox.peerKey
            switch op {
            case "offer":
                guard self.pendingOffer == nil,
                      let b64 = json["contextBase64"],
                      let ctxData = Data(base64Encoded: b64),
                      let envelope = try? NearbyTransferSecurity.decodeEnvelope(ctxData) else {
                    if let activeSession = self.session,
                       let busy = try? JSONSerialization.data(withJSONObject: ["op": "decline"]) {
                        try? activeSession.send(busy, toPeers: [peerBox.peerID], with: .reliable)
                    }
                    return
                }
                let safeName = NearbyTransferSecurity.sanitizeFileName(envelope.fileName)
                self.pendingInSessionPeer = peerBox.peerID
                self.pendingOfferPeerKey = key
                self.pendingOffer = PendingIncomingOffer(
                    senderName: peerBox.displayName,
                    envelope: envelope,
                    safeFileName: safeName
                )
            case "accept":
                if let queued = self.pendingOutgoingByPeerKey.removeValue(forKey: key),
                   let activeSession = self.session {
                    self.dispatchResource(url: queued.url, safeName: queued.safeName, to: queued.peerID, via: activeSession)
                }
            case "decline":
                self.pendingOutgoingByPeerKey.removeValue(forKey: key)
                self.statusMessage = "「\(peerBox.displayName)」拒绝了传输请求"
            default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}

    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {
        if progress.totalUnitCount > Int64(NearbyTransferSecurity.maxTransferBytes) {
            progress.cancel()
            return
        }
        let safeName = NearbyTransferSecurity.sanitizeFileName(resourceName)
        let senderName = peerID.displayName
        let senderKey = "\(peerID.displayName)#\(peerID.hash)"
        let progressRef = progress
        Task { @MainActor in
            guard let expected = self.approvedIncomingByPeerKey[senderKey],
                  expected.safeFileName == safeName else {
                progressRef.cancel()
                self.statusMessage = "已拦截来自「\(senderName)」的未授权或文件名不匹配推送"
                return
            }
            self.statusMessage = "正在接收来自「\(senderName)」的《\(safeName)》…"
        }
    }

    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        let safeName = NearbyTransferSecurity.sanitizeFileName(resourceName)
        let senderName = peerID.displayName
        let senderKey = "\(peerID.displayName)#\(peerID.hash)"
        if let error {
            Task { @MainActor in
                self.statusMessage = "接收《\(safeName)》失败：\(error.localizedDescription)"
            }
            return
        }
        guard let localURL else { return }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NearbyShareInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let destination = tempDir.appendingPathComponent("\(UUID().uuidString.prefix(8))_\(safeName)")

        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: localURL.path)
            let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
            try NearbyTransferSecurity.validateTransferSize(size)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: localURL, to: destination)
            Task { @MainActor in
                guard let expected = self.approvedIncomingByPeerKey.removeValue(forKey: senderKey),
                      expected.safeFileName == safeName,
                      (expected.byteCount <= 0 || size <= expected.byteCount) else {
                    try? FileManager.default.removeItem(at: destination)
                    self.statusMessage = "已拦截来自「\(senderName)」的未授权或内容篡改推送"
                    return
                }
                self.lastReceivedFileURL = destination
                self.statusMessage = "已接收《\(safeName)》（\(max(1, size / 1024)) KB），可立即导入"
            }
        } catch {
            Task { @MainActor in
                self.statusMessage = "文件安全校验未通过：\(error.localizedDescription)"
            }
        }
    }
}

extension NearbyPeerTransferService: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        let senderName = peerID.displayName
        let senderKey = "\(peerID.displayName)#\(peerID.hash)"
        let decoded = context.flatMap { try? NearbyTransferSecurity.decodeEnvelope($0) }
        let envelope = decoded ?? NearbyTransferEnvelope(
            fileName: "共享文件.json",
            byteCount: 0,
            senderName: senderName
        )
        let safeName = NearbyTransferSecurity.sanitizeFileName(envelope.fileName)
        let box = SendableInvitationHandlerBox(invitationHandler)
        Task { @MainActor in
            guard self.pendingOffer == nil else {
                box.call(false, nil)
                return
            }
            self.pendingInvitationHandler = box
            self.pendingInSessionPeer = nil
            self.pendingOfferPeerKey = senderKey
            self.pendingOffer = PendingIncomingOffer(
                senderName: senderName,
                envelope: envelope,
                safeFileName: safeName
            )
        }
    }
}

extension NearbyPeerTransferService: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let peerBox = SendablePeerBox(peerID)
        Task { @MainActor in
            self.peerMap[peerBox.peerKey] = peerBox.peerID
            self.refreshDiscoveredList()
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        let key = "\(peerID.displayName)#\(peerID.hash)"
        Task { @MainActor in
            self.peerMap.removeValue(forKey: key)
            self.refreshDiscoveredList()
        }
    }
}

// MARK: - Zero-Config LAN Reading Progress Snapshot

struct NearbyReadingProgressEntry: Codable, Equatable, Sendable {
    let bookTitle: String
    let author: String
    let chapterIndex: Int
    let charOffset: Int
    let totalChapters: Int
    let lastReadAt: Date
}

struct NearbyReadingProgressSnapshot: Codable, Equatable, Sendable {
    let version: Int
    let deviceName: String
    let exportedAt: Date
    let entries: [NearbyReadingProgressEntry]

    init(
        version: Int = 1,
        deviceName: String,
        exportedAt: Date = .now,
        entries: [NearbyReadingProgressEntry]
    ) {
        self.version = version
        self.deviceName = deviceName
        self.exportedAt = exportedAt
        self.entries = entries
    }
}

enum NearbyProgressSyncEngine {
    nonisolated static let snapshotFileSuffix = ".guanyeprogress.json"

    nonisolated static func isProgressSnapshotFile(_ url: URL) -> Bool {
        url.lastPathComponent.lowercased().hasSuffix(snapshotFileSuffix)
    }

    nonisolated static func normalizedMatchKey(title: String, author: String) -> String {
        let normTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(normTitle)|\(normAuthor)"
    }

    @MainActor
    static func exportSnapshot(
        books: [Book],
        deviceName: String = UIDevice.current.name,
        excludePrivateBooks: Bool = true,
        outputDirectory: URL? = nil
    ) throws -> URL {
        let entries: [NearbyReadingProgressEntry] = books.compactMap { book in
            guard book.isInBookshelf else { return nil }
            if excludePrivateBooks, PrivateBookshelfStore.shared.isPrivate(book.id) { return nil }
            return NearbyReadingProgressEntry(
                bookTitle: book.title,
                author: book.author,
                chapterIndex: book.currentChapterIndex,
                charOffset: book.currentCharOffset,
                totalChapters: book.totalChapters,
                lastReadAt: book.lastReadAt
            )
        }
        let snapshot = NearbyReadingProgressSnapshot(deviceName: deviceName, entries: entries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)

        let dir = outputDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("NearbyShareOutbox", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeDevice = NearbyTransferSecurity.sanitizeFileName(deviceName)
            .replacingOccurrences(of: " ", with: "_")
        let dest = dir.appendingPathComponent("进度同步_\(safeDevice)\(snapshotFileSuffix)")
        try data.write(to: dest, options: .atomic)
        return dest
    }

    /// Merges incoming reading progress entries strictly forward (newer timestamp OR further ahead)
    /// so LAN sync never rolls back local reading progress.
    @MainActor
    @discardableResult
    static func mergeSnapshot(
        from url: URL,
        into books: [Book],
        modelContext: ModelContext
    ) throws -> (updatedBooks: Int, skippedBooks: Int, deviceName: String) {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(NearbyReadingProgressSnapshot.self, from: data)

        var byExactKey: [String: Book] = [:]
        var byTitleOnly: [String: [Book]] = [:]
        for book in books where book.isInBookshelf && !PrivateBookshelfStore.shared.isPrivate(book.id) {
            let key = normalizedMatchKey(title: book.title, author: book.author)
            byExactKey[key] = book
            let titleKey = book.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            byTitleOnly[titleKey, default: []].append(book)
        }

        var updated = 0
        var skipped = 0
        for entry in snapshot.entries {
            let exactKey = normalizedMatchKey(title: entry.bookTitle, author: entry.author)
            let titleKey = entry.bookTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let targetBook: Book? = byExactKey[exactKey] ?? {
                let candidates = byTitleOnly[titleKey] ?? []
                return candidates.count == 1 ? candidates.first : nil
            }()
            guard let book = targetBook else {
                skipped += 1
                continue
            }

            let maxChapter = max(0, max(book.totalChapters, entry.totalChapters) - 1)
            let incomingChapter = min(max(0, entry.chapterIndex), maxChapter)
            let incomingOffset = max(0, entry.charOffset)

            let isFurtherAhead = incomingChapter > book.currentChapterIndex
                || (incomingChapter == book.currentChapterIndex && incomingOffset > book.currentCharOffset)
            let isNewerWithDifferentPosition = entry.lastReadAt > book.lastReadAt
                && (incomingChapter != book.currentChapterIndex || incomingOffset != book.currentCharOffset)

            if isFurtherAhead || isNewerWithDifferentPosition {
                book.currentChapterIndex = incomingChapter
                book.currentCharOffset = incomingOffset
                if entry.lastReadAt > book.lastReadAt {
                    book.lastReadAt = entry.lastReadAt
                }
                updated += 1
            } else {
                skipped += 1
            }
        }

        if updated > 0 {
            try? modelContext.save()
        }
        return (updated, skipped, snapshot.deviceName)
    }
}
