import CryptoKit
import Foundation
import Observation
import SwiftUI
#if canImport(Translation)
import Translation
#endif

// MARK: - Bilingual Mode & Target Language

enum ChapterBilingualMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case bilingual
    case translatedOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "原文"
        case .bilingual: return "双语对照"
        case .translatedOnly: return "仅看译文"
        }
    }

    var nextMode: ChapterBilingualMode {
        switch self {
        case .off: return .bilingual
        case .bilingual: return .translatedOnly
        case .translatedOnly: return .off
        }
    }
}

enum ChapterBilingualTargetLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"
    case japanese = "ja"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .simplifiedChinese: return "简体中文"
        case .english: return "English"
        case .japanese: return "日本語"
        }
    }

    var promptName: String {
        switch self {
        case .simplifiedChinese: return "Simplified Chinese (简体中文)"
        case .english: return "natural idiomatic English"
        case .japanese: return "natural Japanese (日本語)"
        }
    }

    var localeLanguage: Locale.Language {
        switch self {
        case .simplifiedChinese: return Locale.Language(identifier: "zh-Hans")
        case .english: return Locale.Language(identifier: "en")
        case .japanese: return Locale.Language(identifier: "ja")
        }
    }
}

// MARK: - Disk Cache (Caches/BilingualChapters/<bookID>/<sha256>_<lang>.json)

struct BilingualChapterCacheRecord: Codable, Equatable, Sendable {
    let chapterHash: String
    let targetLanguage: String
    let translations: [Int: String]
    let updatedAt: Date
}

enum ChapterBilingualDiskCache {
    static var defaultRootDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("BilingualChapters", isDirectory: true)
    }

    static func sha256Hex(of text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func cacheFileURL(
        bookID: UUID,
        chapterHash: String,
        targetLanguage: ChapterBilingualTargetLanguage,
        baseDirectory: URL? = nil
    ) -> URL {
        let root = baseDirectory ?? defaultRootDirectory
        let safeHash = chapterHash.filter { $0.isHexDigit }
        let safeLang = targetLanguage.rawValue.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let bookDir = root.appendingPathComponent(bookID.uuidString, isDirectory: true)
        return bookDir.appendingPathComponent("\(safeHash)_\(safeLang).json")
    }

    static func load(
        bookID: UUID,
        chapterText: String,
        targetLanguage: ChapterBilingualTargetLanguage,
        baseDirectory: URL? = nil
    ) -> [Int: String]? {
        let hash = sha256Hex(of: chapterText)
        let url = cacheFileURL(bookID: bookID, chapterHash: hash, targetLanguage: targetLanguage, baseDirectory: baseDirectory)
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(BilingualChapterCacheRecord.self, from: data),
              record.chapterHash == hash,
              !record.translations.isEmpty else {
            return nil
        }
        return record.translations
    }

    static func save(
        _ translations: [Int: String],
        bookID: UUID,
        chapterText: String,
        targetLanguage: ChapterBilingualTargetLanguage,
        baseDirectory: URL? = nil
    ) {
        guard !translations.isEmpty else { return }
        let hash = sha256Hex(of: chapterText)
        let url = cacheFileURL(bookID: bookID, chapterHash: hash, targetLanguage: targetLanguage, baseDirectory: baseDirectory)
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let record = BilingualChapterCacheRecord(
            chapterHash: hash,
            targetLanguage: targetLanguage.rawValue,
            translations: translations,
            updatedAt: Date()
        )
        if let data = try? JSONEncoder().encode(record) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func totalBytes(baseDirectory: URL? = nil) -> Int64 {
        let root = baseDirectory ?? defaultRootDirectory
        return BookCacheStorage.fileBytes(in: root)
    }

    static func clear(bookID: UUID, baseDirectory: URL? = nil) {
        let root = baseDirectory ?? defaultRootDirectory
        let dir = root.appendingPathComponent(bookID.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    static func clearAll(baseDirectory: URL? = nil) {
        let root = baseDirectory ?? defaultRootDirectory
        try? FileManager.default.removeItem(at: root)
    }
}

// MARK: - Batch Translation Engine

enum ChapterBilingualTranslationError: LocalizedError, Sendable {
    case aiNotConfigured
    case invalidEndpoint
    case malformedResponse
    case httpError(Int)

    var errorDescription: String? {
        switch self {
        case .aiNotConfigured:
            return "请先在「设置 → AI 伴读助手」配置翻译接口，或使用系统离线直译"
        case .invalidEndpoint:
            return "AI 翻译接口地址无效"
        case .malformedResponse:
            return "翻译结果解析失败，请重试"
        case .httpError(let code):
            return "翻译请求失败（HTTP \(code)）"
        }
    }
}

enum ChapterBilingualEngine {
    static let defaultBatchSize = 10

    /// Parses strict index-mapped JSON (`{"translations": {"0": "...", "1": "..."}}`) from an LLM response,
    /// stripping optional markdown code fences cleanly.
    static func parseTranslationBatchJSON(_ raw: String) -> [Int: String] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            let stripped = lines.dropFirst().dropLast(lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true ? 1 : 0)
            cleaned = stripped.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let firstBrace = cleaned.firstIndex(of: "{"),
              let lastBrace = cleaned.lastIndex(of: "}") else {
            return [:]
        }
        let jsonSlice = String(cleaned[firstBrace...lastBrace])
        guard let data = jsonSlice.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        let dict = (root["translations"] as? [String: Any]) ?? root
        var result: [Int: String] = [:]
        for (k, v) in dict {
            if let idx = Int(k), let text = v as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    result[idx] = trimmed
                }
            }
        }
        return result
    }

    static func translateBatchViaOpenAICompatible(
        batch: [Int: String],
        targetLanguage: ChapterBilingualTargetLanguage,
        baseURL: String,
        apiKey: String,
        modelName: String
    ) async throws -> [Int: String] {
        guard !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChapterBilingualTranslationError.aiNotConfigured
        }
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let endpointString = trimmedBase.hasSuffix("/chat/completions") ? trimmedBase : "\(trimmedBase)/chat/completions"
        guard let url = URL(string: endpointString) else {
            throw ChapterBilingualTranslationError.invalidEndpoint
        }

        let sortedEntries = batch.sorted { $0.key < $1.key }
        var inputObj: [String: String] = [:]
        for (idx, text) in sortedEntries {
            inputObj[String(idx)] = text
        }
        let inputJSON = String(
            data: (try? JSONSerialization.data(withJSONObject: inputObj, options: [.sortedKeys])) ?? Data(),
            encoding: .utf8
        ) ?? "{}"

        let systemPrompt = """
        You are a literary translator. Translate each numbered paragraph into \(targetLanguage.promptName).
        Preserve tone, character voice, and paragraph boundaries.
        Respond ONLY with valid JSON in the exact shape: {"translations": {"0": "...", "1": "..."}}.
        Keep every numeric key identical to the input.
        """

        let body: [String: Any] = [
            "model": modelName.isEmpty ? "gpt-4o-mini" : modelName,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": inputJSON]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 35
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ChapterBilingualTranslationError.httpError(http.statusCode)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw ChapterBilingualTranslationError.malformedResponse
        }
        let parsed = parseTranslationBatchJSON(content)
        guard !parsed.isEmpty else {
            throw ChapterBilingualTranslationError.malformedResponse
        }
        return parsed
    }
}

// MARK: - Observable Store

@Observable
@MainActor
final class ChapterBilingualStore {
    static let shared = ChapterBilingualStore()

    private enum Keys {
        static let mode = "reader.bilingual.mode.v1"
        static let targetLang = "reader.bilingual.targetLang.v1"
        static let preferOffline = "reader.bilingual.preferOffline.v1"
    }

    struct OfflineTranslationRequest: Equatable, Sendable {
        let id: UUID
        let cacheKey: String
        let bookID: UUID
        let chapterText: String
        let targetLanguage: ChapterBilingualTargetLanguage
        let paragraphs: [Int: String]
    }

    private let defaults: UserDefaults
    private let cacheDirectory: URL?

    var mode: ChapterBilingualMode {
        didSet { defaults.set(mode.rawValue, forKey: Keys.mode) }
    }

    var targetLanguage: ChapterBilingualTargetLanguage {
        didSet {
            defaults.set(targetLanguage.rawValue, forKey: Keys.targetLang)
            activeCacheKey = nil
            activeTranslations = [:]
            lastFastLookupSignature = nil
        }
    }

    var preferOfflineSystemTranslation: Bool {
        didSet { defaults.set(preferOfflineSystemTranslation, forKey: Keys.preferOffline) }
    }

    private(set) var isTranslating = false
    private(set) var progressFraction: Double = 0
    private(set) var lastErrorMessage: String? = nil
    private(set) var pendingOfflineRequest: OfflineTranslationRequest? = nil
    private var activeCacheKey: String? = nil
    private var activeTranslations: [Int: String] = [:] {
        didSet { lastFastLookupSignature = nil }
    }
    private var activeTask: Task<Void, Never>? = nil
    private var offlineOnUpdated: (@MainActor () -> Void)? = nil
    @ObservationIgnored private var lastFastLookupSignature: (bookID: UUID, lang: ChapterBilingualTargetLanguage, len: Int, prefix: String, suffix: String)?
    @ObservationIgnored private var lastFastLookupResult: [Int: String] = [:]

    init(defaults: UserDefaults = .standard, cacheDirectory: URL? = nil) {
        self.defaults = defaults
        self.cacheDirectory = cacheDirectory
        self.mode = ChapterBilingualMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .off
        self.targetLanguage = ChapterBilingualTargetLanguage(rawValue: defaults.string(forKey: Keys.targetLang) ?? "") ?? .simplifiedChinese
        self.preferOfflineSystemTranslation = defaults.object(forKey: Keys.preferOffline) as? Bool ?? true
    }

    func cycleMode() -> ChapterBilingualMode {
        mode = mode.nextMode
        if mode == .off {
            cancelActiveTranslation()
        }
        return mode
    }

    func translations(for bookID: UUID, chapterText: String) -> [Int: String] {
        guard mode != .off, !chapterText.isEmpty else { return [:] }
        return cachedTranslationsIgnoringMode(for: bookID, chapterText: chapterText)
    }

    /// Reads cached bilingual translations even when the visual reader mode is `.off` (used by F9 TTS shadowing).
    func cachedTranslationsIgnoringMode(for bookID: UUID, chapterText: String) -> [Int: String] {
        guard !chapterText.isEmpty else { return [:] }
        let sig = (
            bookID: bookID,
            lang: targetLanguage,
            len: chapterText.utf16.count,
            prefix: String(chapterText.prefix(32)),
            suffix: String(chapterText.suffix(32))
        )
        if let cachedSig = lastFastLookupSignature,
           cachedSig.bookID == sig.bookID,
           cachedSig.lang == sig.lang,
           cachedSig.len == sig.len,
           cachedSig.prefix == sig.prefix,
           cachedSig.suffix == sig.suffix {
            return lastFastLookupResult
        }
        let hash = ChapterBilingualDiskCache.sha256Hex(of: chapterText)
        let key = "\(bookID.uuidString):\(hash):\(targetLanguage.rawValue)"
        if activeCacheKey == key, !activeTranslations.isEmpty {
            lastFastLookupSignature = sig
            lastFastLookupResult = activeTranslations
            return activeTranslations
        }
        if let cached = ChapterBilingualDiskCache.load(
            bookID: bookID,
            chapterText: chapterText,
            targetLanguage: targetLanguage,
            baseDirectory: cacheDirectory
        ) {
            activeCacheKey = key
            activeTranslations = cached
            lastFastLookupSignature = sig
            lastFastLookupResult = cached
            return cached
        }
        lastFastLookupSignature = sig
        lastFastLookupResult = [:]
        return [:]
    }

    func cancelActiveTranslation() {
        activeTask?.cancel()
        activeTask = nil
        pendingOfflineRequest = nil
        offlineOnUpdated = nil
        isTranslating = false
        progressFraction = 0
    }

    func ensureTranslations(
        for bookID: UUID,
        chapterText: String,
        forceWhenOff: Bool = false,
        batchTranslator: (@Sendable ([Int: String], ChapterBilingualTargetLanguage) async throws -> [Int: String])? = nil,
        onUpdated: @escaping @MainActor () -> Void
    ) {
        guard (mode != .off || forceWhenOff), !chapterText.isEmpty else {
            cancelActiveTranslation()
            return
        }
        let hash = ChapterBilingualDiskCache.sha256Hex(of: chapterText)
        let key = "\(bookID.uuidString):\(hash):\(targetLanguage.rawValue)"

        // 0ms disk/memory cache hit
        if let cached = ChapterBilingualDiskCache.load(
            bookID: bookID,
            chapterText: chapterText,
            targetLanguage: targetLanguage,
            baseDirectory: cacheDirectory
        ) {
            activeCacheKey = key
            activeTranslations = cached
            lastErrorMessage = nil
            isTranslating = false
            progressFraction = 1.0
            onUpdated()
            return
        }

        // Cancel any previous chapter's in-flight translation
        activeTask?.cancel()
        activeCacheKey = key
        activeTranslations = [:]
        lastErrorMessage = nil
        isTranslating = true
        progressFraction = 0

        let paragraphs = ChapterBodyText.paragraphs(in: chapterText).map(\.text)
        guard !paragraphs.isEmpty else {
            isTranslating = false
            return
        }

        let targetLang = targetLanguage
        let cacheDir = cacheDirectory
        let aiBaseURL = AIReadingCompanionStore.shared.baseURL
        let aiKey = AIReadingCompanionStore.shared.apiKey
        let aiModel = AIReadingCompanionStore.shared.modelName

        #if canImport(Translation)
        if batchTranslator == nil, #available(iOS 18.0, *) {
            let aiReady = !aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !aiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if preferOfflineSystemTranslation || !aiReady {
                var indexed: [Int: String] = [:]
                for (idx, text) in paragraphs.enumerated() {
                    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { indexed[idx] = clean }
                }
                offlineOnUpdated = onUpdated
                pendingOfflineRequest = OfflineTranslationRequest(
                    id: UUID(),
                    cacheKey: key,
                    bookID: bookID,
                    chapterText: chapterText,
                    targetLanguage: targetLang,
                    paragraphs: indexed
                )
                return
            }
        }
        #endif

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let batchSize = ChapterBilingualEngine.defaultBatchSize
            var merged: [Int: String] = [:]
            var offset = 0

            while offset < paragraphs.count {
                if Task.isCancelled { return }
                let end = min(offset + batchSize, paragraphs.count)
                var batch: [Int: String] = [:]
                for idx in offset..<end {
                    let p = paragraphs[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !p.isEmpty { batch[idx] = p }
                }

                if !batch.isEmpty {
                    do {
                        let translated: [Int: String]
                        if let batchTranslator {
                            translated = try await batchTranslator(batch, targetLang)
                        } else {
                            translated = try await ChapterBilingualEngine.translateBatchViaOpenAICompatible(
                                batch: batch,
                                targetLanguage: targetLang,
                                baseURL: aiBaseURL,
                                apiKey: aiKey,
                                modelName: aiModel
                            )
                        }
                        if Task.isCancelled || self.activeCacheKey != key { return }
                        for (idx, val) in translated {
                            merged[idx] = val
                        }
                        self.activeTranslations = merged
                        self.progressFraction = Double(end) / Double(paragraphs.count)
                        ChapterBilingualDiskCache.save(
                            merged,
                            bookID: bookID,
                            chapterText: chapterText,
                            targetLanguage: targetLang,
                            baseDirectory: cacheDir
                        )
                        onUpdated()
                    } catch {
                        if Task.isCancelled || self.activeCacheKey != key { return }
                        self.lastErrorMessage = error.localizedDescription
                        self.isTranslating = false
                        return
                    }
                }
                offset = end
            }

            if !Task.isCancelled && self.activeCacheKey == key {
                self.isTranslating = false
                self.progressFraction = 1.0
            }
        }
    }

    func applyOfflineTranslations(
        _ translated: [Int: String],
        for request: OfflineTranslationRequest
    ) {
        guard activeCacheKey == request.cacheKey else { return }
        pendingOfflineRequest = nil
        activeTranslations = translated
        isTranslating = false
        progressFraction = 1.0
        lastErrorMessage = nil
        ChapterBilingualDiskCache.save(
            translated,
            bookID: request.bookID,
            chapterText: request.chapterText,
            targetLanguage: request.targetLanguage,
            baseDirectory: cacheDirectory
        )
        let callback = offlineOnUpdated
        offlineOnUpdated = nil
        callback?()
    }

    func handleOfflineTranslationFailure(
        _ message: String,
        for request: OfflineTranslationRequest
    ) {
        guard activeCacheKey == request.cacheKey else { return }
        pendingOfflineRequest = nil
        let aiReady = !AIReadingCompanionStore.shared.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !AIReadingCompanionStore.shared.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if aiReady, let callback = offlineOnUpdated {
            offlineOnUpdated = nil
            let prevPrefer = preferOfflineSystemTranslation
            preferOfflineSystemTranslation = false
            ensureTranslations(for: request.bookID, chapterText: request.chapterText, onUpdated: callback)
            preferOfflineSystemTranslation = prevPrefer
            return
        }
        lastErrorMessage = message
        isTranslating = false
        offlineOnUpdated = nil
    }
}

/// Zero-size SwiftUI bridge executing iOS 18+ offline `TranslationSession` batch translation
/// without inflating `ReaderView`'s struct body size.
struct ChapterOfflineTranslationBridgeView: View {
    @State private var store = ChapterBilingualStore.shared
    #if canImport(Translation)
    @State private var sessionConfig: TranslationSession.Configuration?
    @State private var activeRequest: ChapterBilingualStore.OfflineTranslationRequest?
    #endif

    var body: some View {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            let currentReq = activeRequest
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .onChange(of: store.pendingOfflineRequest) { _, next in
                    guard let next else { return }
                    activeRequest = next
                    if sessionConfig == nil {
                        sessionConfig = TranslationSession.Configuration(
                            source: nil,
                            target: next.targetLanguage.localeLanguage
                        )
                    } else {
                        sessionConfig?.target = next.targetLanguage.localeLanguage
                        sessionConfig?.invalidate()
                    }
                }
                .translationTask(sessionConfig) { @Sendable session in
                    guard let req = currentReq else { return }
                    let sorted = req.paragraphs.sorted { $0.key < $1.key }
                    var merged: [Int: String] = [:]
                    do {
                        for (idx, text) in sorted {
                            if Task.isCancelled { return }
                            let resp = try await session.translate(text)
                            let translated = resp.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !translated.isEmpty { merged[idx] = translated }
                        }
                        let finalMerged = merged
                        await MainActor.run {
                            ChapterBilingualStore.shared.applyOfflineTranslations(finalMerged, for: req)
                        }
                    } catch {
                        let errText = error.localizedDescription
                        await MainActor.run {
                            ChapterBilingualStore.shared.handleOfflineTranslationFailure("系统离线翻译失败：\(errText)", for: req)
                        }
                    }
                }
        } else {
            EmptyView()
        }
        #else
        EmptyView()
        #endif
    }
}
