import Foundation
import Observation
import SwiftData
import UIKit

struct GuanyeCloudSyncBookPreview: Codable, Equatable, Sendable, Identifiable {
    let title: String
    let author: String
    let currentChapterIndex: Int
    let totalChapters: Int
    let lastReadAt: String?

    var id: String { "\(title)-\(author)-\(currentChapterIndex)" }
}

struct GuanyeCloudSyncNotePreview: Codable, Equatable, Sendable, Identifiable {
    let bookTitle: String
    let chapterTitle: String
    let excerpt: String
    let content: String
    let createdAt: String?

    var id: String { "\(bookTitle)-\(chapterTitle)-\(content.prefix(24))" }
}

struct GuanyeCloudSyncSummary: Codable, Equatable, Sendable {
    let booksCount: Int
    let notesCount: Int
    let bookmarksCount: Int
    let sourcesCount: Int
    let aiArchivesCount: Int
    let recentBooks: [GuanyeCloudSyncBookPreview]
    let recentNotes: [GuanyeCloudSyncNotePreview]
}

struct GuanyeCloudSyncStatus: Codable, Equatable, Sendable {
    let hasSnapshot: Bool
    let updatedAt: String?
    let deviceName: String?
    let schemaVersion: Int?
    let payloadBytes: Int?
    let sha256: String?
    let summary: GuanyeCloudSyncSummary?
}

/// Zero-config Cloudflare Cloud Space sync service reusing the user's existing ThemeHub Email OTP session.
@Observable
@MainActor
final class GuanyeCloudSpaceService {
    static let shared = GuanyeCloudSpaceService()
    nonisolated static let defaultCatalogURL = "https://themes.huaiju.xyz/catalog.json"

    var status: GuanyeCloudSyncStatus?
    var isBusy = false
    var statusBanner: String?
    var errorMessage: String?

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    var activeCatalogURL: String {
        let raw = ThemeStoreClient.shared.activeSource?.catalogURL ?? ""
        return raw.isEmpty ? Self.defaultCatalogURL : raw
    }

    nonisolated static func resolveBaseOrigin(fromCatalogURL catalogURL: String) -> String {
        let trimmed = catalogURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme,
              let host = url.host else {
            return "https://themes.huaiju.xyz"
        }
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)"
    }

    nonisolated static func endpointURL(path: String, catalogURL: String) -> URL? {
        URL(string: resolveBaseOrigin(fromCatalogURL: catalogURL) + path)
    }

    nonisolated static func workspaceWebURL(catalogURL: String) -> URL? {
        URL(string: resolveBaseOrigin(fromCatalogURL: catalogURL) + "/")
    }

    private func authorizedRequest(path: String, method: String, catalogURL: String) throws -> URLRequest {
        guard let url = Self.endpointURL(path: path, catalogURL: catalogURL) else {
            throw NSError(domain: "GuanyeCloudSpace", code: 1, userInfo: [NSLocalizedDescriptionKey: "云空间服务地址无效"])
        }
        guard let token = ThemeStoreClient.shared.savedHubSessionToken(forCatalogURL: catalogURL), !token.isEmpty else {
            throw NSError(domain: "GuanyeCloudSpace", code: 401, userInfo: [NSLocalizedDescriptionKey: "请先登录观页账号后再使用云空间"])
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 35
        req.setValue("guanye_hub_session=\(token)", forHTTPHeaderField: "Cookie")
        return req
    }

    private static func serverError(from data: Data, statusCode: Int) -> Error {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let msg = json["error"] as? String, !msg.isEmpty {
            return NSError(domain: "GuanyeCloudSpace", code: statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return NSError(domain: "GuanyeCloudSpace", code: statusCode, userInfo: [NSLocalizedDescriptionKey: "请求失败 (HTTP \(statusCode))"])
    }

    func refreshStatus(catalogURL: String? = nil) async {
        let targetCatalog = catalogURL ?? activeCatalogURL
        errorMessage = nil
        do {
            let req = try authorizedRequest(path: "/api/v1/cloud-sync/status", method: "GET", catalogURL: targetCatalog)
            let (data, response) = try await session.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                throw Self.serverError(from: data, statusCode: code)
            }
            status = try JSONDecoder().decode(GuanyeCloudSyncStatus.self, from: data)
        } catch {
            if (error as NSError).code != 401 {
                errorMessage = error.localizedDescription
            } else {
                status = nil
            }
        }
    }

    private func hashDefaultsKey(prefix: String, catalogURL: String) -> String {
        let origin = Self.resolveBaseOrigin(fromCatalogURL: catalogURL)
        let tokenSuffix = String((ThemeStoreClient.shared.savedHubSessionToken(forCatalogURL: catalogURL) ?? "anon").prefix(12))
        return "\(prefix).\(origin).\(tokenSuffix)"
    }

    private func lastUploadedHashes(for catalogURL: String) -> (contentHash: String?, remoteSHA256: String?) {
        let defaults = UserDefaults.standard
        return (
            defaults.string(forKey: hashDefaultsKey(prefix: "guanye.cloudspace.contentHash", catalogURL: catalogURL)),
            defaults.string(forKey: hashDefaultsKey(prefix: "guanye.cloudspace.remoteSHA256", catalogURL: catalogURL))
        )
    }

    private func setLastUploadedHashes(contentHash: String?, remoteSHA256: String?, for catalogURL: String) {
        let defaults = UserDefaults.standard
        let contentKey = hashDefaultsKey(prefix: "guanye.cloudspace.contentHash", catalogURL: catalogURL)
        let remoteKey = hashDefaultsKey(prefix: "guanye.cloudspace.remoteSHA256", catalogURL: catalogURL)
        if let contentHash {
            defaults.set(contentHash, forKey: contentKey)
        } else {
            defaults.removeObject(forKey: contentKey)
        }
        if let remoteSHA256 {
            defaults.set(remoteSHA256, forKey: remoteKey)
        } else {
            defaults.removeObject(forKey: remoteKey)
        }
    }

    func uploadCurrentSnapshot(modelContext: ModelContext, catalogURL: String? = nil) async throws {
        guard !isBusy else { return }
        let targetCatalog = catalogURL ?? activeCatalogURL
        isBusy = true
        errorMessage = nil
        statusBanner = nil
        defer { isBusy = false }

        do {
            let payload = try WebDAVSyncService.buildPayload(
                from: modelContext,
                includeInlineThemeAssets: false,
                scope: .all
            )
            let contentHash = WebDAVSyncService.normalizedPayloadHash(payload)
            let stored = lastUploadedHashes(for: targetCatalog)
            if let contentHash,
               status?.hasSnapshot == true,
               stored.contentHash == contentHash,
               let remoteSHA = status?.sha256,
               stored.remoteSHA256 == remoteSHA {
                statusBanner = "云空间已是最新，无新增变更（已增量跳过）"
                return
            }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let body = try encoder.encode(payload)

            var req = try authorizedRequest(path: "/api/v1/cloud-sync/snapshot", method: "PUT", catalogURL: targetCatalog)
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue(UIDevice.current.name, forHTTPHeaderField: "X-Guanye-Device")
            req.httpBody = body

            let (data, response) = try await session.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                throw Self.serverError(from: data, statusCode: code)
            }
            struct UploadResp: Decodable {
                let updatedAt: String
                let deviceName: String
                let payloadBytes: Int
                let sha256: String
                let summary: GuanyeCloudSyncSummary
            }
            let uploaded = try JSONDecoder().decode(UploadResp.self, from: data)
            status = GuanyeCloudSyncStatus(
                hasSnapshot: true,
                updatedAt: uploaded.updatedAt,
                deviceName: uploaded.deviceName,
                schemaVersion: payload.schemaVersion,
                payloadBytes: uploaded.payloadBytes,
                sha256: uploaded.sha256,
                summary: uploaded.summary
            )
            statusBanner = "已增量上传云空间（本地覆盖云端）：\(uploaded.summary.booksCount) 本书 · \(uploaded.summary.notesCount) 条笔记"
            if let contentHash {
                setLastUploadedHashes(contentHash: contentHash, remoteSHA256: uploaded.sha256, for: targetCatalog)
            }
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
    }

    @discardableResult
    func downloadAndMergeSnapshot(into modelContext: ModelContext, catalogURL: String? = nil) async throws -> WebDAVRestoreSummary {
        guard !isBusy else {
            throw NSError(domain: "GuanyeCloudSpace", code: 409, userInfo: [NSLocalizedDescriptionKey: "云空间正在执行同步任务，请稍候"])
        }
        let targetCatalog = catalogURL ?? activeCatalogURL
        isBusy = true
        errorMessage = nil
        statusBanner = nil
        defer { isBusy = false }

        do {
            let req = try authorizedRequest(path: "/api/v1/cloud-sync/snapshot", method: "GET", catalogURL: targetCatalog)
            let (data, response) = try await session.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                throw Self.serverError(from: data, statusCode: code)
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let payload = try decoder.decode(NovelReaderBackupPayload.self, from: data)
            let summary = try WebDAVSyncService.mergeRestore(payload, into: modelContext)
            setLastUploadedHashes(contentHash: nil, remoteSHA256: nil, for: targetCatalog)
            statusBanner = "已合并云端快照：更新 \(summary.booksUpdated) 本 · 新增 \(summary.booksAdded) 本 · 笔记 +\(summary.notesAdded)"
            return summary
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
    }

    func deleteCloudSnapshot(catalogURL: String? = nil) async throws {
        guard !isBusy else { return }
        let targetCatalog = catalogURL ?? activeCatalogURL
        isBusy = true
        errorMessage = nil
        statusBanner = nil
        defer { isBusy = false }

        do {
            let req = try authorizedRequest(path: "/api/v1/cloud-sync/snapshot", method: "DELETE", catalogURL: targetCatalog)
            let (data, response) = try await session.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                throw Self.serverError(from: data, statusCode: code)
            }
            status = GuanyeCloudSyncStatus(
                hasSnapshot: false,
                updatedAt: nil,
                deviceName: nil,
                schemaVersion: nil,
                payloadBytes: nil,
                sha256: nil,
                summary: nil
            )
            setLastUploadedHashes(contentHash: nil, remoteSHA256: nil, for: targetCatalog)
            statusBanner = "已清空云端快照"
        } catch {
            errorMessage = error.localizedDescription
            throw error
        }
    }
}
