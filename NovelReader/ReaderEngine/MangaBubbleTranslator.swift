import CryptoKit
import Foundation
import Observation
import SwiftUI
import UIKit
import Vision

// MARK: - Manga OCR & Speech Bubble Translation Models

struct MangaOCRTextLine: Codable, Equatable, Sendable {
    let text: String
    /// Normalized top-left `[0, 1]` bounding rect within the manga page.
    let normalizedRect: CGRect
}

struct MangaTranslatedBubble: Identifiable, Codable, Equatable, Sendable {
    let id: String
    /// Normalized top-left `[0, 1]` bounding rect for the clustered speech bubble.
    let normalizedRect: CGRect
    let sourceText: String
    let translatedText: String
}

// MARK: - Deterministic Spatial Bubble Clusterer

enum MangaBubbleClusterer {
    /// Groups adjacent OCR text lines into speech bubbles when their expanded bounding boxes
    /// overlap within `max(lineHeight * 1.4, 0.03)` in normalized coordinates.
    nonisolated static func cluster(lines: [MangaOCRTextLine]) -> [MangaOCRTextLine] {
        let valid = lines
            .map { MangaOCRTextLine(text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), normalizedRect: $0.normalizedRect) }
            .filter { !$0.text.isEmpty && $0.normalizedRect.width > 0.004 && $0.normalizedRect.height > 0.004 }
        guard !valid.isEmpty else { return [] }

        var parent = Array(valid.indices)
        func find(_ i: Int) -> Int {
            var x = i
            while parent[x] != x {
                parent[x] = parent[parent[x]]
                x = parent[x]
            }
            return x
        }
        func unite(_ a: Int, _ b: Int) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb { parent[rb] = ra }
        }

        for i in valid.indices {
            let ri = valid[i].normalizedRect
            let padI = max(min(ri.width, ri.height) * 1.4, 0.03)
            let expI = ri.insetBy(dx: -padI * 0.65, dy: -padI * 0.65)
            for j in (i + 1)..<valid.count {
                let rj = valid[j].normalizedRect
                let padJ = max(min(rj.width, rj.height) * 1.4, 0.03)
                let expJ = rj.insetBy(dx: -padJ * 0.65, dy: -padJ * 0.65)
                if expI.intersects(expJ) {
                    unite(i, j)
                }
            }
        }

        var groups: [Int: [MangaOCRTextLine]] = [:]
        for i in valid.indices {
            groups[find(i), default: []].append(valid[i])
        }

        var bubbles: [MangaOCRTextLine] = []
        bubbles.reserveCapacity(groups.count)
        for group in groups.values {
            var unionRect = group[0].normalizedRect
            var verticalLineCount = 0
            for item in group {
                unionRect = unionRect.union(item.normalizedRect)
                if item.normalizedRect.height > item.normalizedRect.width * 1.35 {
                    verticalLineCount += 1
                }
            }
            let isVerticalBubble = verticalLineCount > group.count / 2
            let ordered = group.sorted { lhs, rhs in
                if isVerticalBubble {
                    if abs(lhs.normalizedRect.midX - rhs.normalizedRect.midX) > 0.015 {
                        return lhs.normalizedRect.midX > rhs.normalizedRect.midX
                    }
                    return lhs.normalizedRect.minY < rhs.normalizedRect.minY
                } else {
                    if abs(lhs.normalizedRect.midY - rhs.normalizedRect.midY) > 0.015 {
                        return lhs.normalizedRect.minY < rhs.normalizedRect.minY
                    }
                    return lhs.normalizedRect.minX < rhs.normalizedRect.minX
                }
            }
            let separator = isVerticalBubble ? "" : " "
            let mergedText = ordered.map(\.text).joined(separator: separator)
            let clampedRect = unionRect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            if !clampedRect.isNull {
                bubbles.append(MangaOCRTextLine(text: mergedText, normalizedRect: clampedRect))
            }
        }

        // Order bubbles top-to-bottom, right-to-left for natural manga flow
        return bubbles.sorted { lhs, rhs in
            if abs(lhs.normalizedRect.minY - rhs.normalizedRect.minY) > 0.08 {
                return lhs.normalizedRect.minY < rhs.normalizedRect.minY
            }
            return lhs.normalizedRect.maxX > rhs.normalizedRect.maxX
        }
    }
}

// MARK: - Disk Cache (Caches/MangaOCR/<sha256>.json)

enum MangaBubbleDiskCache {
    nonisolated static func baseDirectory(fileManager: FileManager = .default) -> URL {
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return caches.appendingPathComponent("MangaOCR", isDirectory: true)
    }

    nonisolated static func sha256Hex(for key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func cacheURL(
        imageKey: String,
        targetLanguage: ChapterBilingualTargetLanguage,
        baseDir: URL? = nil
    ) -> URL {
        let dir = baseDir ?? baseDirectory()
        let hash = sha256Hex(for: "\(imageKey)|\(targetLanguage.rawValue)")
        return dir.appendingPathComponent("\(hash).json")
    }

    nonisolated static func load(
        imageKey: String,
        targetLanguage: ChapterBilingualTargetLanguage,
        baseDir: URL? = nil
    ) -> [MangaTranslatedBubble]? {
        let url = cacheURL(imageKey: imageKey, targetLanguage: targetLanguage, baseDir: baseDir)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([MangaTranslatedBubble].self, from: data)
    }

    nonisolated static func save(
        _ bubbles: [MangaTranslatedBubble],
        imageKey: String,
        targetLanguage: ChapterBilingualTargetLanguage,
        baseDir: URL? = nil
    ) {
        let url = cacheURL(imageKey: imageKey, targetLanguage: targetLanguage, baseDir: baseDir)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(bubbles) {
            try? data.write(to: url, options: .atomic)
        }
    }

    nonisolated static func totalBytes(baseDir: URL? = nil) -> Int64 {
        let dir = baseDir ?? baseDirectory()
        guard let enumerator = FileManager.default.enumerator(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
                total += Int64(size)
            }
        }
        return total
    }

    nonisolated static func clearAll(baseDir: URL? = nil) {
        let dir = baseDir ?? baseDirectory()
        try? FileManager.default.removeItem(at: dir)
    }
}

// MARK: - Vision OCR Engine

enum MangaBubbleOCREngine {
    nonisolated static func recognizeLines(
        in image: UIImage,
        languages: [String] = ["ja-JP", "en-US", "ko-KR"]
    ) async throws -> [MangaOCRTextLine] {
        guard let cgImage = image.cgImage else { return [] }
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = languages
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])
            let observations = request.results ?? []
            return observations.compactMap { obs -> MangaOCRTextLine? in
                guard let candidate = obs.topCandidates(1).first else { return nil }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                // Vision boundingBox uses bottom-left origin; flip Y to top-left normalized [0, 1].
                let box = obs.boundingBox
                let topLeft = CGRect(
                    x: box.origin.x,
                    y: max(0, 1.0 - box.origin.y - box.size.height),
                    width: box.size.width,
                    height: box.size.height
                )
                return MangaOCRTextLine(text: text, normalizedRect: topLeft)
            }
        }.value
    }
}

// MARK: - Observable Manga Bubble Translator Store

@Observable
@MainActor
final class MangaBubbleTranslatorStore {
    static let shared = MangaBubbleTranslatorStore()
    static let maxCachedPages = 48

    private enum Keys {
        static let enabled = "manga.bubbleOCR.enabled.v1"
        static let targetLang = "manga.bubbleOCR.targetLang.v1"
    }

    private let defaults: UserDefaults
    var isOverlayEnabled: Bool {
        didSet { defaults.set(isOverlayEnabled, forKey: Keys.enabled) }
    }
    var targetLanguage: ChapterBilingualTargetLanguage {
        didSet {
            defaults.set(targetLanguage.rawValue, forKey: Keys.targetLang)
            bubblesByKey.removeAll()
        }
    }
    private(set) var bubblesByKey: [String: [MangaTranslatedBubble]] = [:]
    private(set) var inFlightKeys: Set<String> = []
    private(set) var lastErrorMessage: String?
    @ObservationIgnored private var insertionOrder: [String] = []
    @ObservationIgnored private nonisolated(unsafe) var memoryWarningObserver: NSObjectProtocol?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isOverlayEnabled = defaults.bool(forKey: Keys.enabled)
        self.targetLanguage = ChapterBilingualTargetLanguage(
            rawValue: defaults.string(forKey: Keys.targetLang) ?? ""
        ) ?? .simplifiedChinese
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clearMemoryCache()
            }
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func clearMemoryCache() {
        bubblesByKey.removeAll()
        insertionOrder.removeAll()
    }

    func storeInMemory(_ bubbles: [MangaTranslatedBubble], for key: String) {
        bubblesByKey[key] = bubbles
        insertionOrder.removeAll(where: { $0 == key })
        insertionOrder.append(key)
        while insertionOrder.count > Self.maxCachedPages {
            let evicted = insertionOrder.removeFirst()
            bubblesByKey.removeValue(forKey: evicted)
        }
    }

    func bubbles(for cacheKey: String) -> [MangaTranslatedBubble]? {
        bubblesByKey[cacheKey]
    }

    func ensureTranslation(for image: UIImage, cacheKey: String) async {
        guard isOverlayEnabled, !cacheKey.isEmpty else { return }
        if bubblesByKey[cacheKey] != nil || inFlightKeys.contains(cacheKey) { return }

        let lang = targetLanguage
        if let cached = MangaBubbleDiskCache.load(imageKey: cacheKey, targetLanguage: lang) {
            storeInMemory(cached, for: cacheKey)
            return
        }

        inFlightKeys.insert(cacheKey)
        lastErrorMessage = nil
        defer { inFlightKeys.remove(cacheKey) }

        do {
            let rawLines = try await MangaBubbleOCREngine.recognizeLines(in: image)
            let clustered = MangaBubbleClusterer.cluster(lines: rawLines)
            guard !clustered.isEmpty else {
                storeInMemory([], for: cacheKey)
                MangaBubbleDiskCache.save([], imageKey: cacheKey, targetLanguage: lang)
                return
            }

            var batch: [Int: String] = [:]
            for (idx, item) in clustered.enumerated() {
                batch[idx] = item.text
            }
            let translatedMap: [Int: String]
            if AIReadingCompanionStore.shared.isConfigured {
                translatedMap = (try? await ChapterBilingualEngine.translateBatchViaOpenAICompatible(
                    batch: batch,
                    targetLanguage: lang,
                    baseURL: AIReadingCompanionStore.shared.baseURL,
                    apiKey: AIReadingCompanionStore.shared.apiKey,
                    modelName: AIReadingCompanionStore.shared.modelName
                )) ?? [:]
            } else {
                translatedMap = [:]
            }

            let bubbles: [MangaTranslatedBubble] = clustered.enumerated().map { idx, item in
                let translated = translatedMap[idx]?.trimmingCharacters(in: .whitespacesAndNewlines)
                return MangaTranslatedBubble(
                    id: "\(cacheKey)_\(idx)",
                    normalizedRect: item.normalizedRect,
                    sourceText: item.text,
                    translatedText: (translated?.isEmpty == false) ? translated! : item.text
                )
            }
            storeInMemory(bubbles, for: cacheKey)
            MangaBubbleDiskCache.save(bubbles, imageKey: cacheKey, targetLanguage: lang)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }
}

// MARK: - Standalone Frosted Translation Patch Overlay (Stack-Safe Child View)

struct MangaBubbleTranslationOverlayView: View {
    let image: UIImage
    let cacheKey: String
    let palette: AppSkinPalette

    @State private var store = MangaBubbleTranslatorStore.shared
    @State private var revealedOriginalIDs: Set<String> = []

    var body: some View {
        GeometryReader { geo in
            if store.isOverlayEnabled {
                ZStack(alignment: .topLeading) {
                    if let bubbles = store.bubbles(for: cacheKey) {
                        ForEach(bubbles) { bubble in
                            let rect = CGRect(
                                x: bubble.normalizedRect.origin.x * geo.size.width,
                                y: bubble.normalizedRect.origin.y * geo.size.height,
                                width: max(44, bubble.normalizedRect.width * geo.size.width),
                                height: max(28, bubble.normalizedRect.height * geo.size.height)
                            )
                            let showingOriginal = revealedOriginalIDs.contains(bubble.id)
                            let text = showingOriginal ? bubble.sourceText : bubble.translatedText
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    if showingOriginal {
                                        revealedOriginalIDs.remove(bubble.id)
                                    } else {
                                        revealedOriginalIDs.insert(bubble.id)
                                    }
                                }
                            } label: {
                                Text(text)
                                    .font(.system(size: min(14, max(9.5, rect.height * 0.24)), weight: .medium))
                                    .foregroundStyle(palette.inkPrimary)
                                    .multilineTextAlignment(.center)
                                    .minimumScaleFactor(0.65)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 3)
                                    .frame(width: rect.width, height: rect.height)
                                    .background(
                                        palette.cardSurface.opacity(showingOriginal ? 0.88 : 0.94),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(
                                                showingOriginal ? palette.accent : palette.cardBorder,
                                                lineWidth: showingOriginal ? 1.2 : 0.6
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                            .position(x: rect.midX, y: rect.midY)
                        }
                    } else if store.inFlightKeys.contains(cacheKey) {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(palette.accent)
                            Text("识别翻译气泡中…")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .liquidGlassSurface(palette, in: Capsule())
                        .padding(10)
                    }
                }
                .task(id: "\(cacheKey)|\(store.isOverlayEnabled)|\(store.targetLanguage.rawValue)") {
                    await store.ensureTranslation(for: image, cacheKey: cacheKey)
                }
            }
        }
    }
}
