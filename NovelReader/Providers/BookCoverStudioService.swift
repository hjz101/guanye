import Foundation
import ImageIO
import Observation
import SwiftData
import UIKit

// MARK: - Query Cleaning & Candidate Models

enum BookCoverQueryCleaner {
    private static let fileExtensionRegex = try! NSRegularExpression(
        pattern: #"\.(txt|epub|pdf|cbz|cbr|mobi|azw3|docx?)$"#,
        options: [.caseInsensitive]
    )
    private static let authorSuffixRegex = try! NSRegularExpression(
        pattern: #"[\s\-_\|｜]*(?:作者[:：\s].*|by\s+.+)$"#,
        options: [.caseInsensitive]
    )
    private static let bracketNoiseRegex = try! NSRegularExpression(
        pattern: #"[\(（\[【〔][^\)）\]】〕]*(?:精校|校对|全本|完结|完本|完整|无删|未删|番外|整理|合集|排版|清晰|插图|典藏|实体|出版|修仙|TXT|EPUB|PDF)[^\)）\]】〕]*[\)）\]】〕]"#,
        options: [.caseInsensitive]
    )
    private static let trailingNoiseRegex = try! NSRegularExpression(
        pattern: #"[\s\-_\|｜]*(?:精校全本|精校版|校对版|完整版|无删减|全集|全本|完结|完本|珍藏版|合集|实体版)+$"#,
        options: [.caseInsensitive]
    )
    private static let bookQuoteRegex = try! NSRegularExpression(pattern: #"^[《「『"']+|["'』」》]+$"#)

    static func cleanTitle(_ raw: String) -> String {
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return "" }

        var s = original
        s = replace(fileExtensionRegex, in: s, with: "")
        s = replace(authorSuffixRegex, in: s, with: "")
        s = replace(bracketNoiseRegex, in: s, with: "")
        s = replace(trailingNoiseRegex, in: s, with: "")
        s = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "-_|｜·")))
        s = replace(bookQuoteRegex, in: s, with: "")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? original : s
    }

    static func normalizeForCompare(_ text: String) -> String {
        let lowered = text.lowercased()
        let allowed = CharacterSet.alphanumerics
        return String(lowered.unicodeScalars.filter { scalar in
            allowed.contains(scalar) || (0x4E00...0x9FFF).contains(scalar.value)
        })
    }

    static func titleMatchScore(
        query: String,
        candidateTitle: String,
        candidateAuthor: String = "",
        bookAuthor: String = ""
    ) -> Int {
        let q = normalizeForCompare(cleanTitle(query))
        let c = normalizeForCompare(cleanTitle(candidateTitle))
        guard !q.isEmpty, !c.isEmpty else { return 0 }

        var score = 0
        if q == c {
            score = 100
        } else if c.hasPrefix(q) || q.hasPrefix(c) {
            score = 82
        } else if c.contains(q) || q.contains(c) {
            score = 68
        } else {
            let qSet = Set(q)
            let cSet = Set(c)
            let overlap = qSet.intersection(cSet).count
            let denom = max(qSet.count, cSet.count, 1)
            score = Int(Double(overlap) / Double(denom) * 45.0)
        }

        let normBookAuthor = normalizeForCompare(bookAuthor)
        let normCandAuthor = normalizeForCompare(candidateAuthor)
        if !normBookAuthor.isEmpty, !normCandAuthor.isEmpty,
           (normBookAuthor == normCandAuthor || normCandAuthor.contains(normBookAuthor) || normBookAuthor.contains(normCandAuthor)) {
            score += 20
        }
        return score
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}

enum CoverCandidateOrigin: String, Sendable {
    case bookSource = "书源原封"
    case bookDatabase = "图书库"
    case webSearch = "全网搜图"
}

struct CoverCandidate: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let author: String
    let sourceLabel: String
    let imageURL: String
    let referer: String?
    let origin: CoverCandidateOrigin
    let matchScore: Int
}

// MARK: - AI Cover Style & Overlay Definitions

enum AICoverArtStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case orientalInk = "水墨国风"
    case xianxiaEpic = "东方仙侠"
    case darkMystery = "暗黑诡秘"
    case modernUrban = "都市质感"
    case scifiCyber = "赛博科幻"
    case editorialMinimal = "出版极简"
    case animeLightNovel = "轻小说插画"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .orientalInk: return "paintbrush.pointed"
        case .xianxiaEpic: return "cloud.sun"
        case .darkMystery: return "moon.stars"
        case .modernUrban: return "building.2"
        case .scifiCyber: return "sparkles"
        case .editorialMinimal: return "book.closed"
        case .animeLightNovel: return "wand.and.stars"
        }
    }

    var promptStyleDirective: String {
        switch self {
        case .orientalInk:
            return "traditional Chinese ink wash painting on textured rice paper, serene misty mountains, poetic brushwork, restrained mineral pigments, fine art book jacket"
        case .xianxiaEpic:
            return "epic Chinese xianxia fantasy painting, floating celadon peaks, sea of golden clouds, glowing spirit mist, cinematic volumetric lighting, refined painterly detail"
        case .darkMystery:
            return "atmospheric gothic Victorian steampunk mystery illustration, foggy gaslamp alley, crimson moon, moody chiaroscuro oil painting, rich dark palette"
        case .modernUrban:
            return "cinematic modern urban photography aesthetic, twilight city skyline reflections, warm bokeh lights, sophisticated magazine editorial color grading"
        case .scifiCyber:
            return "epic sci-fi space opera and futuristic megastructure concept art, deep indigo cosmos, crisp luminous accents, clean architectural composition"
        case .editorialMinimal:
            return "minimalist literary hardcover book cover artwork, abstract geometric silk and paper collage, refined museum-grade typography-free design, calm harmonious palette"
        case .animeLightNovel:
            return "high-detail Japanese light novel scenic illustration, luminous sky clouds, poetic golden-hour light rays, crisp cel-painted background art"
        }
    }
}

enum CoverTitleOverlayStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case editorialMinimal = "极简出版"
    case classicalVertical = "古风竖排"
    case webNovelBold = "网文大片"
    case artworkOnly = "纯无字画作"

    var id: String { rawValue }
}

// MARK: - AI Cover Configuration Store

enum AICoverProviderProtocol: String, CaseIterable, Identifiable, Codable, Sendable {
    case openAIImages = "openai_images"
    case geminiNative = "gemini_native"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAIImages: return "OpenAI 兼容生图"
        case .geminiNative: return "Gemini 原生生图"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openAIImages: return "https://api.openai.com/v1"
        case .geminiNative: return "https://generativelanguage.googleapis.com"
        }
    }

    var defaultModelName: String {
        switch self {
        case .openAIImages: return "gpt-image-1"
        case .geminiNative: return "gemini-2.5-flash-image"
        }
    }

    var endpointHint: String {
        switch self {
        case .openAIImages: return "/v1/images/generations"
        case .geminiNative: return "/v1beta/models/{model}:generateContent"
        }
    }
}

struct AICoverResolvedConfig: Sendable {
    let apiProtocol: AICoverProviderProtocol
    let baseURL: String
    let modelName: String
    let apiKey: String
}

@Observable
@MainActor
final class AICoverConfigStore {
    static let shared = AICoverConfigStore()

    private enum Keys {
        static let apiProtocol = "ai.cover.protocol.v1"
        static let baseURL = "ai.cover.baseURL.v1"
        static let modelName = "ai.cover.modelName.v1"
        static let linkedCompanionProfileID = "ai.cover.linkedCompanionProfileID.v1"
        static let customAPIKeyAccount = "ai.cover.customAPIKey.v1"
        static let defaultArtStyle = "ai.cover.defaultArtStyle.v1"
        static let defaultOverlayStyle = "ai.cover.defaultOverlayStyle.v1"
    }

    private let defaults: UserDefaults
    private let credentials: CredentialVault

    var apiProtocol: AICoverProviderProtocol {
        didSet { defaults.set(apiProtocol.rawValue, forKey: Keys.apiProtocol) }
    }
    var customBaseURL: String {
        didSet { defaults.set(customBaseURL, forKey: Keys.baseURL) }
    }
    var modelName: String {
        didSet { defaults.set(modelName, forKey: Keys.modelName) }
    }
    /// When non-empty, reuses the matching `AICompanionProfile`'s baseURL & Keychain API key.
    var linkedCompanionProfileID: String {
        didSet { defaults.set(linkedCompanionProfileID, forKey: Keys.linkedCompanionProfileID) }
    }
    var defaultArtStyle: AICoverArtStyle {
        didSet { defaults.set(defaultArtStyle.rawValue, forKey: Keys.defaultArtStyle) }
    }
    var defaultOverlayStyle: CoverTitleOverlayStyle {
        didSet { defaults.set(defaultOverlayStyle.rawValue, forKey: Keys.defaultOverlayStyle) }
    }

    var customAPIKey: String {
        get { credentials.value(account: Keys.customAPIKeyAccount) }
        set { credentials.set(newValue, account: Keys.customAPIKeyAccount, debounce: true) }
    }

    init(defaults: UserDefaults = .standard, credentials: CredentialVault = .shared) {
        self.defaults = defaults
        self.credentials = credentials
        let rawProto = defaults.string(forKey: Keys.apiProtocol) ?? ""
        let proto = AICoverProviderProtocol(rawValue: rawProto) ?? .openAIImages
        self.apiProtocol = proto
        self.customBaseURL = defaults.string(forKey: Keys.baseURL) ?? proto.defaultBaseURL
        self.modelName = defaults.string(forKey: Keys.modelName) ?? proto.defaultModelName
        self.linkedCompanionProfileID = defaults.string(forKey: Keys.linkedCompanionProfileID) ?? ""
        self.defaultArtStyle = AICoverArtStyle(rawValue: defaults.string(forKey: Keys.defaultArtStyle) ?? "") ?? .orientalInk
        self.defaultOverlayStyle = CoverTitleOverlayStyle(rawValue: defaults.string(forKey: Keys.defaultOverlayStyle) ?? "") ?? .editorialMinimal
    }

    func linkCompanionProfile(_ profile: AICompanionProfile) {
        linkedCompanionProfileID = profile.id
        switch profile.apiProtocol {
        case .geminiNative:
            apiProtocol = .geminiNative
            if modelName.isEmpty || modelName == AICoverProviderProtocol.openAIImages.defaultModelName {
                modelName = AICoverProviderProtocol.geminiNative.defaultModelName
            }
        case .openAIChatCompletions, .openAIResponses, .anthropicMessages:
            apiProtocol = .openAIImages
            if modelName.isEmpty || modelName == AICoverProviderProtocol.geminiNative.defaultModelName {
                modelName = AICoverProviderProtocol.openAIImages.defaultModelName
            }
        }
    }

    func resolvedConfig(companionStore: AIReadingCompanionStore = .shared) -> AICoverResolvedConfig? {
        let model = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedModel = model.isEmpty ? apiProtocol.defaultModelName : model

        if !linkedCompanionProfileID.isEmpty,
           let profile = companionStore.profiles.first(where: { $0.id == linkedCompanionProfileID }) {
            let key = companionStore.apiKey(for: profile.id).trimmingCharacters(in: .whitespacesAndNewlines)
            let base = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !base.isEmpty else { return nil }
            return AICoverResolvedConfig(apiProtocol: apiProtocol, baseURL: base, modelName: resolvedModel, apiKey: key)
        }

        let base = customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = customAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, !key.isEmpty else { return nil }
        return AICoverResolvedConfig(apiProtocol: apiProtocol, baseURL: base, modelName: resolvedModel, apiKey: key)
    }

    var isConfigured: Bool {
        resolvedConfig() != nil
    }
}

// MARK: - Book Cover Studio Engine

enum BookCoverStudioError: LocalizedError {
    case invalidURL
    case downloadFailed
    case aiNotConfigured
    case safetyBlocked(String)
    case apiError(String)
    case emptyImageResult

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "无效的图片或接口地址"
        case .downloadFailed: return "图片下载失败，请尝试其他候选或直接粘贴图片"
        case .aiNotConfigured: return "请先配置生图 API（或一键复用已有的 AI 伴读接口）"
        case .safetyBlocked(let msg): return "触发内容安全限制：\(msg)"
        case .apiError(let msg): return msg
        case .emptyImageResult: return "接口未返回可用图片数据"
        }
    }
}

enum BookCoverStudioService {

    // MARK: - Missing Cover Detection & Cover Persistence

    @MainActor
    static func isMissingCover(_ book: Book) -> Bool {
        if let remote = book.coverRemoteURL?.trimmingCharacters(in: .whitespacesAndNewlines), !remote.isEmpty {
            return false
        }
        if let local = book.coverLocalPath?.trimmingCharacters(in: .whitespacesAndNewlines), !local.isEmpty {
            let full = LocalFileStorage.booksRootDirectory
                .appendingPathComponent(book.id.uuidString, isDirectory: true)
                .appendingPathComponent(local)
            if FileManager.default.fileExists(atPath: full.path) {
                return false
            }
        }
        return true
    }

    static func downsampleToCoverJPEG(_ image: UIImage, maxPixelSize: CGFloat = 960, quality: CGFloat = 0.88) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let maxSide = max(size.width * image.scale, size.height * image.scale)
        let targetScale = maxSide > maxPixelSize ? (maxPixelSize / maxSide) : 1.0
        let targetSize = CGSize(
            width: max(1, (size.width * image.scale * targetScale).rounded()),
            height: max(1, (size.height * image.scale * targetScale).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let rendered = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return rendered.jpegData(compressionQuality: quality)
    }

    static func downsampleToCoverJPEG(data: Data, maxPixelSize: Int = 960) -> Data? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return UIImage(cgImage: cg).jpegData(compressionQuality: 0.88)
            }
        }
        return UIImage(data: data).flatMap { downsampleToCoverJPEG($0, maxPixelSize: CGFloat(maxPixelSize)) }
    }

    @MainActor
    @discardableResult
    static func applyCoverImage(_ image: UIImage, to book: Book, modelContext: ModelContext) throws -> String {
        guard let jpeg = downsampleToCoverJPEG(image) else {
            throw BookCoverStudioError.emptyImageResult
        }
        let oldRel = book.coverLocalPath
        let relPath = try LocalFileStorage.saveCustomCover(jpeg, for: book.id)
        if let oldRel, !oldRel.isEmpty {
            LocalCoverImageCache.invalidate(bookID: book.id, relativePath: oldRel)
            // Clean up previous custom_cover_*.jpg so repeated cover edits don't accumulate files.
            if oldRel.hasPrefix("custom_cover_"), oldRel != relPath {
                let oldURL = LocalFileStorage.booksRootDirectory
                    .appendingPathComponent(book.id.uuidString, isDirectory: true)
                    .appendingPathComponent(oldRel)
                try? FileManager.default.removeItem(at: oldURL)
            }
        }
        LocalCoverImageCache.invalidate(bookID: book.id, relativePath: relPath)
        book.coverLocalPath = relPath
        try? modelContext.save()
        return relPath
    }

    @MainActor
    static func clearCustomCover(for book: Book, modelContext: ModelContext) {
        if let oldRel = book.coverLocalPath, !oldRel.isEmpty {
            LocalCoverImageCache.invalidate(bookID: book.id, relativePath: oldRel)
            if oldRel.hasPrefix("custom_cover_") {
                let oldURL = LocalFileStorage.booksRootDirectory
                    .appendingPathComponent(book.id.uuidString, isDirectory: true)
                    .appendingPathComponent(oldRel)
                try? FileManager.default.removeItem(at: oldURL)
            }
        }
        book.coverLocalPath = nil
        try? modelContext.save()
    }

    static func downloadImage(from rawURL: String, referer: String? = nil, session: URLSession = .shared) async throws -> UIImage {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw BookCoverStudioError.invalidURL }

        if let cached = await CoverImageCache.shared.loadImage(for: trimmed, referer: referer) {
            return cached
        }

        guard let parsed = CoverImageCache.parseCoverRequest(trimmed, fallbackReferer: referer) else {
            throw BookCoverStudioError.invalidURL
        }
        var request = URLRequest(url: parsed.url, timeoutInterval: 15)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        for (k, v) in parsed.headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
                forHTTPHeaderField: "User-Agent"
            )
        }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw BookCoverStudioError.downloadFailed
        }
        guard !data.isEmpty, data.count <= 15 * 1024 * 1024, let img = UIImage(data: data) else {
            throw BookCoverStudioError.downloadFailed
        }
        return img
    }

    // MARK: - 1. Book Source Original Cover Search

    static func searchBookSourceCovers(
        keyword: String,
        bookAuthor: String = "",
        sources: [LegadoBookSource],
        maxSources: Int = 10
    ) async -> [CoverCandidate] {
        let cleaned = BookCoverQueryCleaner.cleanTitle(keyword)
        guard !cleaned.isEmpty else { return [] }

        let searchable = sources
            .filter { src in
                guard let sURL = src.searchUrl, !sURL.isEmpty, src.ruleSearch != nil else { return false }
                return true
            }
            .sorted { lhs, rhs in
                // Prefer novel text sources (bookSourceType == 0) first, then lower customOrder.
                let lNovel = lhs.bookSourceType == 0 ? 0 : 1
                let rNovel = rhs.bookSourceType == 0 ? 0 : 1
                if lNovel != rNovel { return lNovel < rNovel }
                return (lhs.customOrder ?? 0) < (rhs.customOrder ?? 0)
            }
            .prefix(maxSources)

        guard !searchable.isEmpty else { return [] }

        let sourceList = Array(searchable)
        var collected: [CoverCandidate] = []

        await withTaskGroup(of: [CoverCandidate].self) { group in
            var nextIndex = 0
            let maxConcurrent = 4

            func enqueue(_ source: LegadoBookSource) {
                group.addTask {
                    await fetchSingleSourceCovers(source: source, keyword: cleaned, bookAuthor: bookAuthor)
                }
            }

            while nextIndex < min(maxConcurrent, sourceList.count) {
                enqueue(sourceList[nextIndex])
                nextIndex += 1
            }

            while let batch = await group.next() {
                collected.append(contentsOf: batch)
                if nextIndex < sourceList.count && !Task.isCancelled {
                    enqueue(sourceList[nextIndex])
                    nextIndex += 1
                }
            }
        }

        return deduplicateAndSort(collected)
    }

    private static func fetchSingleSourceCovers(
        source: LegadoBookSource,
        keyword: String,
        bookAuthor: String
    ) async -> [CoverCandidate] {
        await withTaskGroup(of: [CoverCandidate].self) { group in
            group.addTask {
                let results = (try? await LegadoProvider(source: source).search(keyword: keyword, page: 1)) ?? []
                return results.compactMap { item -> CoverCandidate? in
                    guard let cover = item.coverURL?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !cover.isEmpty else { return nil }
                    let score = BookCoverQueryCleaner.titleMatchScore(
                        query: keyword,
                        candidateTitle: item.title,
                        candidateAuthor: item.author,
                        bookAuthor: bookAuthor
                    )
                    return CoverCandidate(
                        id: cover,
                        title: item.title,
                        author: item.author,
                        sourceLabel: source.bookSourceName,
                        imageURL: cover,
                        referer: source.bookSourceUrl,
                        origin: .bookSource,
                        matchScore: score
                    )
                }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(8))
                return []
            }
            let first = await group.next() ?? []
            group.cancelAll()
            return first
        }
    }

    // MARK: - 2. Web & Book Database Cover Search

    static func searchWebCovers(
        keyword: String,
        bookAuthor: String = "",
        session: URLSession = .shared
    ) async -> [CoverCandidate] {
        let cleaned = BookCoverQueryCleaner.cleanTitle(keyword)
        guard !cleaned.isEmpty else { return [] }

        async let googleTask = fetchGoogleBooksCovers(keyword: cleaned, bookAuthor: bookAuthor, session: session)
        async let openLibTask = fetchOpenLibraryCovers(keyword: cleaned, bookAuthor: bookAuthor, session: session)
        async let bingTask = fetchBingTallImageCovers(keyword: cleaned, bookAuthor: bookAuthor, session: session)

        let combined = await googleTask + openLibTask + bingTask
        return deduplicateAndSort(combined)
    }

    private static func fetchGoogleBooksCovers(
        keyword: String,
        bookAuthor: String,
        session: URLSession
    ) async -> [CoverCandidate] {
        var comps = URLComponents(string: "https://www.googleapis.com/books/v1/volumes")
        comps?.queryItems = [
            URLQueryItem(name: "q", value: keyword),
            URLQueryItem(name: "maxResults", value: "10")
        ]
        guard let url = comps?.url else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return []
        }
        return parseGoogleBooksResponse(data, query: keyword, bookAuthor: bookAuthor)
    }

    static func parseGoogleBooksResponse(_ data: Data, query: String, bookAuthor: String = "") -> [CoverCandidate] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else {
            return []
        }
        var results: [CoverCandidate] = []
        for item in items {
            guard let info = item["volumeInfo"] as? [String: Any],
                  let links = info["imageLinks"] as? [String: Any] else { continue }
            let rawLink = (links["large"] as? String)
                ?? (links["medium"] as? String)
                ?? (links["thumbnail"] as? String)
                ?? (links["smallThumbnail"] as? String)
            guard var coverURL = rawLink?.trimmingCharacters(in: .whitespacesAndNewlines), !coverURL.isEmpty else { continue }
            if coverURL.hasPrefix("http://") {
                coverURL = "https://" + coverURL.dropFirst("http://".count)
            }
            coverURL = coverURL.replacingOccurrences(of: "zoom=1", with: "zoom=2")
                .replacingOccurrences(of: "&edge=curl", with: "")
            let title = (info["title"] as? String) ?? query
            let authors = (info["authors"] as? [String])?.joined(separator: " / ") ?? ""
            let score = BookCoverQueryCleaner.titleMatchScore(
                query: query,
                candidateTitle: title,
                candidateAuthor: authors,
                bookAuthor: bookAuthor
            )
            results.append(CoverCandidate(
                id: coverURL,
                title: title,
                author: authors,
                sourceLabel: "Google Books",
                imageURL: coverURL,
                referer: nil,
                origin: .bookDatabase,
                matchScore: score
            ))
        }
        return results
    }

    private static func fetchOpenLibraryCovers(
        keyword: String,
        bookAuthor: String,
        session: URLSession
    ) async -> [CoverCandidate] {
        var comps = URLComponents(string: "https://openlibrary.org/search.json")
        comps?.queryItems = [
            URLQueryItem(name: "title", value: keyword),
            URLQueryItem(name: "limit", value: "8")
        ]
        guard let url = comps?.url else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return []
        }
        return parseOpenLibraryResponse(data, query: keyword, bookAuthor: bookAuthor)
    }

    static func parseOpenLibraryResponse(_ data: Data, query: String, bookAuthor: String = "") -> [CoverCandidate] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let docs = root["docs"] as? [[String: Any]] else {
            return []
        }
        var results: [CoverCandidate] = []
        for doc in docs {
            guard let coverID = doc["cover_i"] as? Int, coverID > 0 else { continue }
            let coverURL = "https://covers.openlibrary.org/b/id/\(coverID)-L.jpg"
            let title = (doc["title"] as? String) ?? query
            let authors = (doc["author_name"] as? [String])?.prefix(2).joined(separator: " / ") ?? ""
            let score = BookCoverQueryCleaner.titleMatchScore(
                query: query,
                candidateTitle: title,
                candidateAuthor: authors,
                bookAuthor: bookAuthor
            )
            results.append(CoverCandidate(
                id: coverURL,
                title: title,
                author: authors,
                sourceLabel: "Open Library",
                imageURL: coverURL,
                referer: nil,
                origin: .bookDatabase,
                matchScore: score
            ))
        }
        return results
    }

    private static func fetchBingTallImageCovers(
        keyword: String,
        bookAuthor: String,
        session: URLSession
    ) async -> [CoverCandidate] {
        var comps = URLComponents(string: "https://www.bing.com/images/search")
        comps?.queryItems = [
            URLQueryItem(name: "q", value: "\(keyword) 小说 封面"),
            URLQueryItem(name: "qft", value: "+filterui:aspect-tall"),
            URLQueryItem(name: "form", value: "IRFLTR")
        ]
        guard let url = comps?.url else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        req.setValue("zh-CN,zh;q=0.9,en;q=0.7", forHTTPHeaderField: "Accept-Language")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8) else {
            return []
        }
        return parseBingImageHTML(html, query: keyword)
    }

    static func parseBingImageHTML(_ html: String, query: String, limit: Int = 18) -> [CoverCandidate] {
        // Bing embeds per-result metadata JSON inside `m="{&quot;murl&quot;:&quot;https://...&quot;,...}"`
        guard let regex = try? NSRegularExpression(pattern: #"m="(\{[^"]*?murl[^"]*?\})""#) else {
            return []
        }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        var results: [CoverCandidate] = []
        var seen: Set<String> = []

        for m in matches {
            if results.count >= limit { break }
            guard let r = Range(m.range(at: 1), in: html) else { continue }
            let rawJSON = String(html[r])
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&#39;", with: "'")
            guard let data = rawJSON.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let rawURL = (dict["murl"] as? String) ?? (dict["turl"] as? String) ?? ""
            guard rawURL.hasPrefix("http://") || rawURL.hasPrefix("https://"),
                  seen.insert(rawURL).inserted else { continue }
            let title = (dict["t"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? query
            let referer = dict["purl"] as? String
            let score = BookCoverQueryCleaner.titleMatchScore(query: query, candidateTitle: title)
            results.append(CoverCandidate(
                id: rawURL,
                title: title.isEmpty ? query : title,
                author: "",
                sourceLabel: "Bing 图搜",
                imageURL: rawURL,
                referer: referer,
                origin: .webSearch,
                matchScore: score
            ))
        }
        return results
    }

    static func deduplicateAndSort(_ items: [CoverCandidate]) -> [CoverCandidate] {
        var bestByURL: [String: CoverCandidate] = [:]
        for item in items {
            let key = item.imageURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            if let existing = bestByURL[key] {
                if item.matchScore > existing.matchScore {
                    bestByURL[key] = item
                }
            } else {
                bestByURL[key] = item
            }
        }
        return bestByURL.values.sorted { lhs, rhs in
            if lhs.matchScore != rhs.matchScore { return lhs.matchScore > rhs.matchScore }
            if lhs.origin != rhs.origin {
                let rank: (CoverCandidateOrigin) -> Int = {
                    switch $0 {
                    case .bookSource: return 0
                    case .bookDatabase: return 1
                    case .webSearch: return 2
                    }
                }
                return rank(lhs.origin) < rank(rhs.origin)
            }
            return lhs.sourceLabel < rhs.sourceLabel
        }
    }

    // MARK: - 3. Safe Book Excerpt Extraction for AI Prompt

    @MainActor
    static func extractSafeBookExcerpt(for book: Book, maxChars: Int = 500) -> String {
        let intro = book.intro.trimmingCharacters(in: .whitespacesAndNewlines)
        if intro.count >= 25 {
            return String(intro.prefix(maxChars))
        }
        guard book.sourceType == .localTXT else { return intro }
        let fileURL = LocalFileStorage.normalizedTXTURL(for: book.id)
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return intro }
        defer { try? handle.close() }
        guard let chunk = try? handle.read(upToCount: 4_096), !chunk.isEmpty else { return intro }
        let text = String(data: chunk, encoding: .utf8) ?? ""
        return String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxChars))
    }

    // MARK: - 4. AI Cover Artwork Generation (OpenAI Images + Gemini Native)

    static func buildFallbackVisualPrompt(
        title: String,
        style: AICoverArtStyle,
        extraHint: String,
        styleOnly: Bool = false
    ) -> String {
        let cleanExtra = extraHint.trimmingCharacters(in: .whitespacesAndNewlines)
        if styleOnly {
            return "Vertical book cover background illustration in \(style.promptStyleDirective). Rich atmospheric scenery, clean negative space at top or bottom for book title layout. Strictly NO text, NO letters, NO Chinese characters, NO watermark, NO logo, NO border frame."
        }
        let cleanTitle = BookCoverQueryCleaner.cleanTitle(title)
        var parts: [String] = [
            "Vertical 2:3 novel cover background artwork inspired by the theme and mood of the Chinese novel '\(cleanTitle)'.",
            "Art style: \(style.promptStyleDirective)."
        ]
        if !cleanExtra.isEmpty {
            parts.append("Key visual elements: \(cleanExtra).")
        }
        parts.append("Leave balanced clean space for typography. Strictly NO text, NO typography, NO letters, NO Chinese characters, NO watermark, NO signature, wholesome scenic art.")
        return parts.joined(separator: " ")
    }

    @MainActor
    static func distillVisualPromptIfAvailable(
        title: String,
        author: String,
        excerpt: String,
        style: AICoverArtStyle,
        extraHint: String,
        useCompanionAI: Bool
    ) async -> String {
        let fallback = buildFallbackVisualPrompt(title: title, style: style, extraHint: extraHint)
        guard useCompanionAI, AIReadingCompanionStore.shared.isConfigured else {
            return fallback
        }
        let cleanTitle = BookCoverQueryCleaner.cleanTitle(title)
        let system = """
        You are an art director for literary book covers. Given a book title, style preference, and optional excerpt, output ONLY ONE concise English image-generation prompt (max 80 words) describing purely atmospheric, safe-for-work scenery, objects, lighting, and palette.
        Rules:
        - NEVER include any NSFW, violent, explicit, or sensitive descriptions; abstract everything into poetic landscapes, architecture, symbols, and lighting.
        - MUST end with: "Vertical 2:3 composition, strictly no text, no letters, no watermark."
        - Output only the prompt text, no markdown, no explanation.
        """
        var user = "Book title: \(cleanTitle)\nAuthor: \(author)\nTarget art style: \(style.rawValue) (\(style.promptStyleDirective))"
        if !extraHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            user += "\nUser extra motif: \(extraHint)"
        }
        if !excerpt.isEmpty {
            user += "\nExcerpt (for mood only): \(excerpt.prefix(400))"
        }
        do {
            let distilled = try await AIReadingCompanionStore.shared.askWithPrompt(
                systemPrompt: system,
                userPrompt: user,
                maxTokens: 200
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            return distilled.count >= 20 ? distilled : fallback
        } catch {
            return fallback
        }
    }

    static func generateAICoverArtwork(
        prompt: String,
        styleOnlyFallbackPrompt: String,
        config: AICoverResolvedConfig,
        openAISize: String = "1024x1536",
        session: URLSession = .shared
    ) async throws -> UIImage {
        do {
            return try await executeImageRequest(prompt: prompt, config: config, openAISize: openAISize, session: session)
        } catch BookCoverStudioError.safetyBlocked {
            // Auto-downgrade to a pure scenic style-only prompt when the book title/excerpt triggers safety filtering.
            return try await executeImageRequest(prompt: styleOnlyFallbackPrompt, config: config, openAISize: openAISize, session: session)
        }
    }

    private static func executeImageRequest(
        prompt: String,
        config: AICoverResolvedConfig,
        openAISize: String,
        session: URLSession
    ) async throws -> UIImage {
        switch config.apiProtocol {
        case .openAIImages:
            return try await requestOpenAIImage(prompt: prompt, config: config, size: openAISize, session: session)
        case .geminiNative:
            return try await requestGeminiImage(prompt: prompt, config: config, session: session)
        }
    }

    static func resolveOpenAIImagesURL(from rawBase: String) -> URL? {
        let trimmed = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        if normalized.hasSuffix("/images/generations") {
            return URL(string: normalized)
        }
        if normalized.hasSuffix("/chat/completions") {
            return URL(string: String(normalized.dropLast("/chat/completions".count)) + "/images/generations")
        }
        if normalized.hasSuffix("/responses") {
            return URL(string: String(normalized.dropLast("/responses".count)) + "/images/generations")
        }
        if let parsed = URL(string: normalized) {
            let lastSegment = parsed.lastPathComponent.lowercased()
            let hasVersionedSegment = lastSegment == "openai"
                || lastSegment.range(of: #"^v\d+(alpha|beta)?$"#, options: .regularExpression) != nil
            if hasVersionedSegment {
                return URL(string: normalized + "/images/generations")
            }
        }
        return URL(string: normalized + "/v1/images/generations")
    }

    static func resolveGeminiImageURL(from rawBase: String, model: String) -> URL? {
        let trimmed = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var normalized = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        if normalized.contains(":generateContent") {
            return URL(string: normalized)
        }
        if normalized.hasSuffix("/v1beta/openai") {
            normalized = String(normalized.dropLast("/openai".count))
        } else if normalized.hasSuffix("/v1") {
            normalized = String(normalized.dropLast("/v1".count))
        }
        if normalized.hasSuffix("/v1beta") {
            return URL(string: "\(normalized)/models/\(encodedModel):generateContent")
        }
        return URL(string: "\(normalized)/v1beta/models/\(encodedModel):generateContent")
    }

    private static func requestOpenAIImage(
        prompt: String,
        config: AICoverResolvedConfig,
        size: String = "1024x1536",
        session: URLSession
    ) async throws -> UIImage {
        guard let url = resolveOpenAIImagesURL(from: config.baseURL) else {
            throw BookCoverStudioError.invalidURL
        }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")

        let payload: [String: Any] = [
            "model": config.modelName,
            "prompt": prompt,
            "n": 1,
            "size": size
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = extractAPIErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            if isSafetyRefusalMessage(msg) {
                throw BookCoverStudioError.safetyBlocked(msg)
            }
            // Some third-party gateways reject 1024x1536 and expect 1024x1024; retry once with 1024x1024.
            if http.statusCode == 400, size != "1024x1024", msg.lowercased().contains("size") {
                var retryPayload = payload
                retryPayload["size"] = "1024x1024"
                request.httpBody = try JSONSerialization.data(withJSONObject: retryPayload)
                let (retryData, retryResp) = try await session.data(for: request)
                if let rHTTP = retryResp as? HTTPURLResponse, (200...299).contains(rHTTP.statusCode) {
                    return try await parseOpenAIImageResponse(retryData, session: session)
                }
            }
            if http.statusCode == 404 {
                let host = url.host ?? config.baseURL
                throw BookCoverStudioError.apiError("接口返回 404（\(msg)）：\(host) 不支持 /images/generations 生图或模型「\(config.modelName)」不存在，请在「生图接口配置」切换支持生图的接口与模型。")
            }
            throw BookCoverStudioError.apiError(msg)
        }
        return try await parseOpenAIImageResponse(data, session: session)
    }

    static func parseOpenAIImageResponse(_ data: Data, session: URLSession = .shared) async throws -> UIImage {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]],
              let first = items.first else {
            throw BookCoverStudioError.emptyImageResult
        }
        if let b64 = first["b64_json"] as? String,
           let raw = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
           let img = UIImage(data: raw) {
            return img
        }
        if let urlStr = first["url"] as? String, !urlStr.isEmpty {
            return try await downloadImage(from: urlStr, referer: nil, session: session)
        }
        throw BookCoverStudioError.emptyImageResult
    }

    private static func requestGeminiImage(
        prompt: String,
        config: AICoverResolvedConfig,
        session: URLSession
    ) async throws -> UIImage {
        guard let url = resolveGeminiImageURL(from: config.baseURL, model: config.modelName) else {
            throw BookCoverStudioError.invalidURL
        }
        var request = URLRequest(url: url, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.apiKey, forHTTPHeaderField: "x-goog-api-key")

        let payload: [String: Any] = [
            "contents": [
                ["parts": [["text": prompt]]]
            ],
            "generationConfig": [
                "responseModalities": ["IMAGE"]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = extractAPIErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            if isSafetyRefusalMessage(msg) {
                throw BookCoverStudioError.safetyBlocked(msg)
            }
            if http.statusCode == 404 {
                let host = url.host ?? config.baseURL
                throw BookCoverStudioError.apiError("接口返回 404（\(msg)）：\(host) 不支持 Gemini 生图路径或模型「\(config.modelName)」不存在，请在「生图接口配置」检查协议与模型名。")
            }
            throw BookCoverStudioError.apiError(msg)
        }
        return try parseGeminiImageResponse(data)
    }

    static func parseGeminiImageResponse(_ data: Data) throws -> UIImage {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BookCoverStudioError.emptyImageResult
        }
        if let feedback = root["promptFeedback"] as? [String: Any],
           let blockReason = feedback["blockReason"] as? String, !blockReason.isEmpty {
            throw BookCoverStudioError.safetyBlocked(blockReason)
        }
        if let candidates = root["candidates"] as? [[String: Any]] {
            for candidate in candidates {
                if let finishReason = candidate["finishReason"] as? String,
                   finishReason.uppercased().contains("SAFETY") || finishReason.uppercased().contains("PROHIBITED") {
                    throw BookCoverStudioError.safetyBlocked(finishReason)
                }
                if let content = candidate["content"] as? [String: Any],
                   let parts = content["parts"] as? [[String: Any]] {
                    for part in parts {
                        if let inline = (part["inlineData"] as? [String: Any]) ?? (part["inline_data"] as? [String: Any]),
                           let b64 = inline["data"] as? String,
                           let raw = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
                           let img = UIImage(data: raw) {
                            return img
                        }
                    }
                }
            }
        }
        throw BookCoverStudioError.emptyImageResult
    }

    static func isSafetyRefusalMessage(_ message: String) -> Bool {
        let lower = message.lowercased()
        let markers = ["safety", "content_policy", "policy violation", "moderation", "prohibited", "blocked", "sensitive"]
        return markers.contains(where: { lower.contains($0) })
    }

    private static func extractAPIErrorMessage(from data: Data) -> String? {
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = root["error"] as? [String: Any], let msg = err["message"] as? String {
                return msg
            }
            if let msg = root["message"] as? String {
                return msg
            }
        }
        return String(data: data, encoding: .utf8)?.prefix(200).description
    }

    // MARK: - 5. Native Book Cover Typography Compositor (900×1200 3:4)

    static func renderCompositeCover(
        artwork: UIImage,
        title: String,
        author: String,
        style: CoverTitleOverlayStyle
    ) -> UIImage {
        let canvas = CGSize(width: 900, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: canvas, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext

            // 1. Aspect-fill artwork onto 3:4 canvas
            let imgSize = artwork.size
            let scale = max(canvas.width / max(imgSize.width, 1), canvas.height / max(imgSize.height, 1))
            let drawW = imgSize.width * scale
            let drawH = imgSize.height * scale
            let drawRect = CGRect(
                x: (canvas.width - drawW) / 2,
                y: (canvas.height - drawH) / 2,
                width: drawW,
                height: drawH
            )
            artwork.draw(in: drawRect)

            let displayTitle = BookCoverQueryCleaner.cleanTitle(title)
            let displayAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)

            switch style {
            case .artworkOnly:
                break

            case .editorialMinimal:
                drawGradientScrim(cg: cg, canvas: canvas, fromY: canvas.height * 0.50, toY: canvas.height, topAlpha: 0.0, bottomAlpha: 0.78)
                let titleFont = serifFont(size: displayTitle.count > 9 ? 62 : 76, weight: .bold)
                let titlePara = NSMutableParagraphStyle()
                titlePara.alignment = .left
                titlePara.lineSpacing = 8
                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: titleFont,
                    .foregroundColor: UIColor.white,
                    .paragraphStyle: titlePara,
                    .shadow: makeShadow(alpha: 0.45, blur: 10, offsetY: 3)
                ]
                let titleBox = CGRect(x: 68, y: 760, width: canvas.width - 136, height: 240)
                let titleRect = (displayTitle as NSString).boundingRect(
                    with: titleBox.size,
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: titleAttrs,
                    context: nil
                )
                let titleOriginY = 1040 - titleRect.height - (displayAuthor.isEmpty ? 0 : 62)
                (displayTitle as NSString).draw(
                    in: CGRect(x: 68, y: max(620, titleOriginY), width: canvas.width - 136, height: titleRect.height + 10),
                    withAttributes: titleAttrs
                )

                // Hairline accent bar
                cg.setFillColor(UIColor.white.withAlphaComponent(0.68).cgColor)
                cg.fill(CGRect(x: 68, y: 1054, width: 72, height: 3))

                if !displayAuthor.isEmpty {
                    let authorAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 32, weight: .medium),
                        .foregroundColor: UIColor.white.withAlphaComponent(0.88),
                        .shadow: makeShadow(alpha: 0.4, blur: 6, offsetY: 2)
                    ]
                    ("\(displayAuthor) 著" as NSString).draw(
                        in: CGRect(x: 68, y: 1078, width: canvas.width - 136, height: 48),
                        withAttributes: authorAttrs
                    )
                }

            case .classicalVertical:
                // Translucent rice-paper cartouche in upper-right corner
                let chars = Array(displayTitle.prefix(12))
                let charSize: CGFloat = chars.count > 7 ? 56 : 68
                let stepY: CGFloat = charSize + 10
                let cartoucheW: CGFloat = 128
                let cartoucheH: CGFloat = min(canvas.height - 200, CGFloat(max(chars.count, 2)) * stepY + 120)
                let cartoucheRect = CGRect(x: canvas.width - cartoucheW - 64, y: 76, width: cartoucheW, height: cartoucheH)

                let bgPath = UIBezierPath(roundedRect: cartoucheRect, cornerRadius: 10)
                UIColor(red: 0.97, green: 0.95, blue: 0.90, alpha: 0.88).setFill()
                bgPath.fill()
                UIColor(red: 0.36, green: 0.28, blue: 0.22, alpha: 0.55).setStroke()
                bgPath.lineWidth = 2.5
                bgPath.stroke()

                let innerPath = UIBezierPath(roundedRect: cartoucheRect.insetBy(dx: 8, dy: 8), cornerRadius: 6)
                UIColor(red: 0.36, green: 0.28, blue: 0.22, alpha: 0.32).setStroke()
                innerPath.lineWidth = 1.2
                innerPath.stroke()

                let inkFont = serifFont(size: charSize, weight: .bold)
                let inkPara = NSMutableParagraphStyle()
                inkPara.alignment = .center
                let inkAttrs: [NSAttributedString.Key: Any] = [
                    .font: inkFont,
                    .foregroundColor: UIColor(red: 0.14, green: 0.11, blue: 0.09, alpha: 1.0),
                    .paragraphStyle: inkPara
                ]
                for (i, ch) in chars.enumerated() {
                    let y = cartoucheRect.minY + 34 + CGFloat(i) * stepY
                    if y + charSize > cartoucheRect.maxY - 56 { break }
                    (String(ch) as NSString).draw(
                        in: CGRect(x: cartoucheRect.minX, y: y, width: cartoucheW, height: charSize + 8),
                        withAttributes: inkAttrs
                    )
                }

                // Vermilion seal stamp at bottom of cartouche
                let sealSize: CGFloat = 34
                let sealRect = CGRect(
                    x: cartoucheRect.midX - sealSize / 2,
                    y: cartoucheRect.maxY - sealSize - 18,
                    width: sealSize,
                    height: sealSize
                )
                UIColor(red: 0.72, green: 0.18, blue: 0.15, alpha: 0.92).setFill()
                UIBezierPath(roundedRect: sealRect, cornerRadius: 5).fill()
                let sealPara = NSMutableParagraphStyle()
                sealPara.alignment = .center
                ("藏" as NSString).draw(
                    in: CGRect(x: sealRect.minX, y: sealRect.minY + 4, width: sealSize, height: sealSize),
                    withAttributes: [
                        .font: serifFont(size: 20, weight: .bold),
                        .foregroundColor: UIColor.white,
                        .paragraphStyle: sealPara
                    ]
                )

                if !displayAuthor.isEmpty {
                    let authorPillW: CGFloat = 48
                    let authorChars = Array(displayAuthor.prefix(8))
                    let authorH = CGFloat(authorChars.count) * 32 + 34
                    let authorRect = CGRect(x: cartoucheRect.minX - authorPillW - 18, y: cartoucheRect.minY + 24, width: authorPillW, height: authorH)
                    UIColor(red: 0.10, green: 0.09, blue: 0.08, alpha: 0.56).setFill()
                    UIBezierPath(roundedRect: authorRect, cornerRadius: 8).fill()
                    for (i, ch) in authorChars.enumerated() {
                        (String(ch) as NSString).draw(
                            in: CGRect(x: authorRect.minX, y: authorRect.minY + 14 + CGFloat(i) * 32, width: authorPillW, height: 32),
                            withAttributes: [
                                .font: serifFont(size: 24, weight: .medium),
                                .foregroundColor: UIColor.white.withAlphaComponent(0.92),
                                .paragraphStyle: sealPara
                            ]
                        )
                    }
                }

            case .webNovelBold:
                drawGradientScrim(cg: cg, canvas: canvas, fromY: 0, toY: canvas.height * 0.44, topAlpha: 0.62, bottomAlpha: 0.0)
                drawGradientScrim(cg: cg, canvas: canvas, fromY: canvas.height * 0.72, toY: canvas.height, topAlpha: 0.0, bottomAlpha: 0.68)

                let titlePara = NSMutableParagraphStyle()
                titlePara.alignment = .center
                titlePara.lineSpacing = 10
                let titleFont = serifFont(size: displayTitle.count > 8 ? 72 : 88, weight: .heavy)
                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: titleFont,
                    .foregroundColor: UIColor(red: 1.0, green: 0.97, blue: 0.90, alpha: 1.0),
                    .strokeColor: UIColor.black.withAlphaComponent(0.55),
                    .strokeWidth: -2.2,
                    .paragraphStyle: titlePara,
                    .shadow: makeShadow(alpha: 0.72, blur: 16, offsetY: 6)
                ]
                (displayTitle as NSString).draw(
                    in: CGRect(x: 64, y: 112, width: canvas.width - 128, height: 280),
                    withAttributes: titleAttrs
                )

                if !displayAuthor.isEmpty {
                    let badgeText = "  \(displayAuthor) · 著  "
                    let authorFont = UIFont.systemFont(ofSize: 32, weight: .semibold)
                    let textW = (badgeText as NSString).size(withAttributes: [.font: authorFont]).width
                    let pillW = min(canvas.width - 140, textW + 44)
                    let pillRect = CGRect(x: (canvas.width - pillW) / 2, y: 1068, width: pillW, height: 60)
                    UIColor.black.withAlphaComponent(0.45).setFill()
                    UIBezierPath(roundedRect: pillRect, cornerRadius: 30).fill()
                    UIColor.white.withAlphaComponent(0.35).setStroke()
                    let border = UIBezierPath(roundedRect: pillRect, cornerRadius: 30)
                    border.lineWidth = 1.5
                    border.stroke()

                    let authorPara = NSMutableParagraphStyle()
                    authorPara.alignment = .center
                    (badgeText as NSString).draw(
                        in: CGRect(x: pillRect.minX, y: pillRect.minY + 11, width: pillRect.width, height: 42),
                        withAttributes: [
                            .font: authorFont,
                            .foregroundColor: UIColor.white,
                            .paragraphStyle: authorPara
                        ]
                    )
                }
            }
        }
    }

    private static func serifFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        if let desc = base.fontDescriptor.withDesign(.serif) {
            return UIFont(descriptor: desc, size: size)
        }
        return base
    }

    private static func makeShadow(alpha: CGFloat, blur: CGFloat, offsetY: CGFloat) -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(alpha)
        shadow.shadowBlurRadius = blur
        shadow.shadowOffset = CGSize(width: 0, height: offsetY)
        return shadow
    }

    private static func drawGradientScrim(
        cg: CGContext,
        canvas: CGSize,
        fromY: CGFloat,
        toY: CGFloat,
        topAlpha: CGFloat,
        bottomAlpha: CGFloat
    ) {
        let colors = [
            UIColor.black.withAlphaComponent(topAlpha).cgColor,
            UIColor.black.withAlphaComponent(bottomAlpha).cgColor
        ] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else {
            return
        }
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: fromY),
            end: CGPoint(x: 0, y: toY),
            options: []
        )
    }
}
