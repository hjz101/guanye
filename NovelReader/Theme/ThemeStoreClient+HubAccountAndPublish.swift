import CryptoKit
import Foundation
import UIKit

struct ThemeStoreHubUser: Codable, Equatable, Sendable {
    let id: String
    let email: String?
    let displayName: String
    let avatarUrl: String?
    let role: String
}

struct ThemeStoreComment: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let themeId: String
    let userId: String
    let authorName: String
    let body: String
    let createdAt: String
}

struct ThemeStorePreviewManifest: Codable, Equatable, Hashable, Sendable {
    var lightBg: String?
    var lightPaper: String?
    var lightInk: String?
    var lightAccent: String?
    var darkBg: String?
    var darkPaper: String?
    var darkInk: String?
    var darkAccent: String?
    var iconCount: Int?
    var hasWallpaper: Bool?
}

struct ThemeStoreMultipartFile: Sendable {
    let fieldName: String
    let fileName: String
    let mimeType: String
    let data: Data
}

extension ThemeStoreClient {

    // MARK: - Keychain Session Storage

    nonisolated static func hubSessionAccount(forOrigin origin: String) -> String {
        let digest = SHA256.hash(data: Data(origin.lowercased().utf8))
        let hex = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "themeStore.hubSession.\(hex)"
    }

    nonisolated static func extractSessionToken(fromSetCookie header: String) -> String? {
        // Parses `guanye_hub_session=<token>; ...` from HTTP Set-Cookie header.
        for segment in header.components(separatedBy: ",") {
            let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
            if let range = trimmed.range(of: "guanye_hub_session=") {
                let after = trimmed[range.upperBound...]
                let value = after.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
                let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { return cleaned }
            }
        }
        return nil
    }

    func savedHubSessionToken(forCatalogURL catalogURL: String) -> String? {
        let origin = Self.baseOriginURL(from: catalogURL)
        let val = KeychainHelper.read(account: Self.hubSessionAccount(forOrigin: origin)).stringValue
        return val.isEmpty ? nil : val
    }

    private func saveHubSessionToken(_ token: String, forCatalogURL catalogURL: String) {
        let origin = Self.baseOriginURL(from: catalogURL)
        KeychainHelper.save(token, account: Self.hubSessionAccount(forOrigin: origin))
    }

    private func makeHubRequest(
        path: String,
        catalogURL: String,
        method: String = "GET",
        timeout: TimeInterval = 20
    ) throws -> URLRequest {
        let origin = Self.baseOriginURL(from: catalogURL)
        guard let url = URL(string: "\(origin)\(path)"),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased() else {
            throw ThemeStoreError.invalidURL
        }
        let isLocalhost = (host == "localhost" || host == "127.0.0.1")
        guard scheme == "https" || (scheme == "http" && isLocalhost),
              isLocalhost || WebArticleImporter.isSafePublicURL(url) else {
            throw ThemeStoreError.invalidURL
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(origin, forHTTPHeaderField: "Origin")
        if let token = savedHubSessionToken(forCatalogURL: catalogURL) {
            req.setValue("guanye_hub_session=\(token)", forHTTPHeaderField: "Cookie")
        }
        return req
    }

    private static func parseServerErrorMessage(from data: Data, statusCode: Int) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? String, !err.isEmpty {
            return err
        }
        return ThemeStoreError.badHTTPStatus(statusCode).localizedDescription
    }

    // MARK: - Hub Account Auth (Email OTP)

    func fetchHubCurrentUser(catalogURL: String) async {
        guard let req = try? makeHubRequest(path: "/api/v1/auth/me", catalogURL: catalogURL, method: "GET") else {
            hubUser = nil
            return
        }
        struct MeResponse: Decodable { let user: ThemeStoreHubUser? }
        guard let (data, response) = try? await apiSession.data(for: req),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(MeResponse.self, from: data) else {
            return
        }
        hubUser = decoded.user
    }

    func sendHubOTP(email: String, inviteCode: String = "", catalogURL: String) async throws -> String {
        var req = try makeHubRequest(path: "/api/v1/auth/email/send-otp", catalogURL: catalogURL, method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload: [String: String] = ["email": email.trimmingCharacters(in: .whitespacesAndNewlines)]
        let trimmedInvite = inviteCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedInvite.isEmpty {
            payload["inviteCode"] = trimmedInvite
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await apiSession.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ThemeStoreError.badHTTPStatus(0) }
        guard (200...299).contains(http.statusCode) else {
            throw ThemeStoreError.serverMessage(Self.parseServerErrorMessage(from: data, statusCode: http.statusCode))
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let msg = obj["message"] as? String ?? "验证码已发送"
            if let devCode = obj["devCode"] as? String {
                return "\(msg)（本地验证码：\(devCode)）"
            }
            return msg
        }
        return "验证码已发送"
    }

    @discardableResult
    func verifyHubOTP(
        email: String,
        code: String,
        displayName: String,
        inviteCode: String = "",
        catalogURL: String
    ) async throws -> ThemeStoreHubUser {
        var req = try makeHubRequest(path: "/api/v1/auth/email/verify", catalogURL: catalogURL, method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload: [String: String] = [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "code": code.trimmingCharacters(in: .whitespacesAndNewlines),
            "displayName": displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        ]
        let trimmedInvite = inviteCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedInvite.isEmpty {
            payload["inviteCode"] = trimmedInvite
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await apiSession.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ThemeStoreError.badHTTPStatus(0) }
        guard (200...299).contains(http.statusCode) else {
            throw ThemeStoreError.serverMessage(Self.parseServerErrorMessage(from: data, statusCode: http.statusCode))
        }
        if let setCookie = http.value(forHTTPHeaderField: "Set-Cookie"),
           let token = Self.extractSessionToken(fromSetCookie: setCookie) {
            saveHubSessionToken(token, forCatalogURL: catalogURL)
        }
        struct VerifyResponse: Decodable { let user: ThemeStoreHubUser }
        let decoded = try JSONDecoder().decode(VerifyResponse.self, from: data)
        hubUser = decoded.user
        return decoded.user
    }

    func logoutHub(catalogURL: String) async {
        if let req = try? makeHubRequest(path: "/api/v1/auth/logout", catalogURL: catalogURL, method: "POST") {
            _ = try? await apiSession.data(for: req)
        }
        saveHubSessionToken("", forCatalogURL: catalogURL)
        hubUser = nil
    }

    // MARK: - Social: Likes & Comments

    func toggleLike(themeID: String, catalogURL: String) async throws -> (liked: Bool, likesCount: Int) {
        guard let encodedID = themeID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw ThemeStoreError.invalidURL
        }
        let req = try makeHubRequest(path: "/api/v1/themes/\(encodedID)/like", catalogURL: catalogURL, method: "POST")
        let (data, response) = try await apiSession.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ThemeStoreError.badHTTPStatus(0) }
        guard (200...299).contains(http.statusCode) else {
            throw ThemeStoreError.serverMessage(Self.parseServerErrorMessage(from: data, statusCode: http.statusCode))
        }
        struct LikeResponse: Decodable { let liked: Bool; let likesCount: Int }
        let decoded = try JSONDecoder().decode(LikeResponse.self, from: data)
        return (decoded.liked, decoded.likesCount)
    }

    func fetchComments(themeID: String, catalogURL: String) async -> [ThemeStoreComment] {
        guard let encodedID = themeID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let req = try? makeHubRequest(path: "/api/v1/themes/\(encodedID)/comments", catalogURL: catalogURL, method: "GET") else {
            return []
        }
        struct CommentsResponse: Decodable { let comments: [ThemeStoreComment] }
        guard let (data, response) = try? await apiSession.data(for: req),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(CommentsResponse.self, from: data) else {
            return []
        }
        return decoded.comments
    }

    func postComment(themeID: String, body: String, catalogURL: String) async throws -> ThemeStoreComment {
        guard let encodedID = themeID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw ThemeStoreError.invalidURL
        }
        var req = try makeHubRequest(path: "/api/v1/themes/\(encodedID)/comments", catalogURL: catalogURL, method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["body": body])
        let (data, response) = try await apiSession.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ThemeStoreError.badHTTPStatus(0) }
        guard (200...299).contains(http.statusCode) else {
            throw ThemeStoreError.serverMessage(Self.parseServerErrorMessage(from: data, statusCode: http.statusCode))
        }
        struct PostResp: Decodable { let comment: ThemeStoreComment }
        return try JSONDecoder().decode(PostResp.self, from: data).comment
    }

    func deleteComment(themeID: String, commentID: String, catalogURL: String) async throws {
        guard let encodedID = themeID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let encodedCID = commentID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw ThemeStoreError.invalidURL
        }
        let req = try makeHubRequest(
            path: "/api/v1/themes/\(encodedID)/comments/\(encodedCID)",
            catalogURL: catalogURL,
            method: "DELETE"
        )
        let (data, response) = try await apiSession.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ThemeStoreError.badHTTPStatus(0) }
        guard (200...299).contains(http.statusCode) else {
            throw ThemeStoreError.serverMessage(Self.parseServerErrorMessage(from: data, statusCode: http.statusCode))
        }
    }

    // MARK: - Direct In-App Publish / Push Revision

    /// Builds the public OpenGraph share page URL (`/t/<id>`) for a remote theme item.
    nonisolated static func sharePageURL(themeID: String, catalogURL: String) -> URL? {
        guard let normalized = normalizedCatalogURL(from: catalogURL),
              let components = URLComponents(string: normalized),
              let scheme = components.scheme,
              let host = components.host,
              let encoded = themeID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        let portSuffix = components.port.map { ":\($0)" } ?? ""
        return URL(string: "\(scheme)://\(host)\(portSuffix)/t/\(encoded)")
    }

    nonisolated static func buildPreviewManifest(for pack: ThemePack) -> ThemeStorePreviewManifest {
        let lightPalette = AppSkinPalette.palette(for: pack, colorScheme: .light)
        let darkPalette = AppSkinPalette.palette(for: pack, colorScheme: .dark)
        let hasWallpaper = pack.chrome.backgroundImageFilename != nil
            || pack.chrome.darkBackgroundImageFilename != nil
            || pack.readerPaper.backgroundImageFilename != nil
            || pack.readerPaper.darkBackgroundImageFilename != nil
        return ThemeStorePreviewManifest(
            lightBg: UIColor(lightPalette.canvasTop).hexString,
            lightPaper: pack.readerPaper.lightBackgroundHex ?? UIColor(lightPalette.cardSurface).hexString,
            lightInk: pack.readerPaper.lightTextHex ?? UIColor(lightPalette.inkPrimary).hexString,
            lightAccent: UIColor(lightPalette.accent).hexString,
            darkBg: UIColor(darkPalette.canvasTop).hexString,
            darkPaper: pack.readerPaper.darkBackgroundHex ?? UIColor(darkPalette.cardSurface).hexString,
            darkInk: pack.readerPaper.darkTextHex ?? UIColor(darkPalette.inkPrimary).hexString,
            darkAccent: UIColor(darkPalette.accent).hexString,
            iconCount: pack.iconOverrides.count,
            hasWallpaper: hasWallpaper
        )
    }

    nonisolated static func buildMultipartBody(
        fields: [(name: String, value: String)],
        files: [ThemeStoreMultipartFile],
        boundary: String
    ) -> Data {
        var body = Data()
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }
        for file in files {
            let safeFilename = file.fileName.replacingOccurrences(of: "\"", with: "_")
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(file.fieldName)\"; filename=\"\(safeFilename)\"\r\n".utf8))
            body.append(Data("Content-Type: \(file.mimeType)\r\n\r\n".utf8))
            body.append(file.data)
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        return body
    }

    @discardableResult
    func publishOrPushLocalPack(
        pack: ThemePack,
        themeManager: ThemeManager,
        catalogURL: String,
        tags: String,
        changelog: String,
        existingRemoteID: String?,
        includePosterPreview: Bool = true,
        extraPreviewImages: [Data] = []
    ) async throws -> ThemeStoreCatalogItem {
        let archiveURL = try ThemeArchiveService.exportArchive(pack: pack, assetStore: themeManager.assetStore)
        defer { try? FileManager.default.removeItem(at: archiveURL) }
        let archiveData = try Data(contentsOf: archiveURL)
        guard archiveData.count <= Self.maxArchiveBytes else {
            throw ThemeStoreError.archiveTooLarge
        }

        let manifest = Self.buildPreviewManifest(for: pack)
        let manifestJSON = (try? String(data: JSONEncoder().encode(manifest), encoding: .utf8)) ?? ""

        let lightHex = manifest.lightBg ?? "#F7F5F0"
        let darkHex = manifest.darkBg ?? "#141518"
        let accentHex = manifest.lightAccent ?? "#B43E32"

        var fields: [(String, String)] = [
            ("kind", "theme"),
            ("name", String(pack.name.prefix(40))),
            ("tagline", String(pack.tagline.prefix(80))),
            ("tags", tags),
            ("changelog", changelog.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "首次发布" : String(changelog.prefix(240))),
            ("accentHex", accentHex),
            ("canvasLightHex", lightHex),
            ("canvasDarkHex", darkHex),
            ("baseSkin", pack.baseSkin.rawValue),
            ("minAppSchema", String(pack.version))
        ]
        if !manifestJSON.isEmpty {
            fields.append(("previewManifest", manifestJSON))
        }

        var files: [ThemeStoreMultipartFile] = [
            ThemeStoreMultipartFile(
                fieldName: "archive",
                fileName: "\(pack.name.isEmpty ? "theme" : pack.name).qtheme",
                mimeType: "application/octet-stream",
                data: archiveData
            )
        ]

        var previewPayloads: [Data] = []
        for rawData in extraPreviewImages.prefix(3) where !rawData.isEmpty && rawData.count <= 2 * 1024 * 1024 {
            previewPayloads.append(rawData)
        }
        if includePosterPreview,
           previewPayloads.count < 3,
           let poster = ThemePosterRenderer.renderPosterImage(for: pack, assetStore: themeManager.assetStore),
           let jpeg = poster.jpegData(compressionQuality: 0.84),
           jpeg.count <= 2 * 1024 * 1024 {
            previewPayloads.append(jpeg)
        }
        for (idx, imgData) in previewPayloads.prefix(3).enumerated() {
            files.append(ThemeStoreMultipartFile(
                fieldName: "previews",
                fileName: "preview_\(idx + 1).jpg",
                mimeType: "image/jpeg",
                data: imgData
            ))
        }

        let path: String
        if let remoteID = existingRemoteID, !remoteID.isEmpty,
           let encodedID = remoteID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            path = "/api/v1/themes/\(encodedID)/revisions"
        } else {
            path = "/api/v1/themes"
        }

        let boundary = "GuanyeHubBoundary-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        var req = try makeHubRequest(path: path, catalogURL: catalogURL, method: "POST", timeout: 60)
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.buildMultipartBody(fields: fields, files: files, boundary: boundary)

        let (data, response) = try await apiSession.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw ThemeStoreError.badHTTPStatus(0) }
        guard (200...299).contains(http.statusCode) else {
            throw ThemeStoreError.serverMessage(Self.parseServerErrorMessage(from: data, statusCode: http.statusCode))
        }

        struct PublishResp: Decodable { let theme: ThemeStoreCatalogItem }
        let published = try JSONDecoder().decode(PublishResp.self, from: data).theme

        // Bind remoteSource metadata back to the local pack so subsequent edits can one-tap push a new revision
        if let normalizedCatalog = Self.normalizedCatalogURL(from: catalogURL) {
            var updatedPack = pack
            updatedPack.remoteSource = ThemeRemoteSourceMetadata(
                catalogBaseURL: normalizedCatalog,
                remoteID: published.id,
                installedRevision: published.revision,
                installedSHA256: published.sha256.lowercased(),
                author: published.author,
                changelog: published.changelog,
                hasLocalEdits: false
            )
            themeManager.updatePack(updatedPack)
        }

        await refreshCatalog(urlString: catalogURL)
        return published
    }
}
