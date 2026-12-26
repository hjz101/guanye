import Foundation
import Observation
import PhotosUI
import SwiftUI
import UIKit

/// Portrait art style for AI-generated book character avatars.
enum CharacterAvatarArtStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto
    case orientalGuofeng
    case animeIllustration
    case realisticPortrait
    case chibiCartoon

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "智能匹配"
        case .orientalGuofeng: return "国风插画"
        case .animeIllustration: return "动漫厚涂"
        case .realisticPortrait: return "写实肖像"
        case .chibiCartoon: return "Q 版卡通"
        }
    }

    var shortHint: String {
        switch self {
        case .auto: return "历史国风 · 仙侠动漫 · 都市写实"
        case .orientalGuofeng: return "水墨工笔 · 古装质感"
        case .animeIllustration: return "二次元厚涂 · 仙侠玄幻"
        case .realisticPortrait: return "电影光影 · 现代写实"
        case .chibiCartoon: return "萌系圆润 · 轻松治愈"
        }
    }

    var systemImage: String {
        switch self {
        case .auto: return "wand.and.stars"
        case .orientalGuofeng: return "paintbrush.pointed"
        case .animeIllustration: return "sparkles"
        case .realisticPortrait: return "person.crop.circle"
        case .chibiCartoon: return "face.smiling"
        }
    }

    /// Resolves `.auto` into a concrete art style based on book title, synopsis, and character profile.
    nonisolated static func resolveStyle(
        preferred: CharacterAvatarArtStyle,
        bookTitle: String,
        bookIntro: String = "",
        characterSummary: String = ""
    ) -> CharacterAvatarArtStyle {
        if preferred != .auto { return preferred }
        let corpus = "\(bookTitle) \(bookIntro) \(characterSummary)".lowercased()

        // 1. History / Wuxia / Ancient court -> Guofeng
        let guofengKeywords = [
            "历史", "架空历史", "宋", "唐", "明", "汉", "秦", "三国", "魏晋", "隋", "清", "大周", "大乾", "大奉",
            "绍宋", "官家", "皇帝", "朝堂", "宰相", "将军", "北伐", "女真", "西夏", "西辽", "武侠", "江湖",
            "侠客", "锦衣卫", "王爷", "世子", "侯府", "宫廷", "古言", "权谋", "科举", "士大夫", "书生", "大明", "大唐"
        ]
        // 2. Xianxia / Xuanhuan / Fantasy / Anime -> Anime illustration
        let animeKeywords = [
            "仙侠", "修仙", "修真", "玄幻", "奇幻", "斗罗", "遮天", "凡人", "剑仙", "仙尊", "道君", "道祖",
            "宗门", "筑基", "金丹", "元婴", "灵气", "法宝", "道侣", "魔教", "诡秘", "序列", "克苏鲁",
            "异仙", "道诡", "系统", "穿越异界", "魔法", "法师", "精灵", "勇者", "轻小说", "二次元", "灵根", "飞升"
        ]
        // 3. Modern / Urban / Mystery / Sci-Fi -> Realistic portrait
        let realisticKeywords = [
            "都市", "现代", "刑侦", "悬疑", "推理", "侦探", "科幻", "赛博", "星际", "末世", "职场", "商战",
            "谍战", "年代", "警察", "医生", "律师", "总裁", "金融", "黑客", "特工", "太空", "机甲"
        ]
        // 4. Cozy / Cute / Comedy -> Chibi cartoon
        let chibiKeywords = [
            "萌宠", "日常", "治愈", "童话", "Q版", "搞笑", "萌娃", "奶爸", "种田日常", "甜宠"
        ]

        let scores: [(CharacterAvatarArtStyle, Int)] = [
            (.orientalGuofeng, scoreMatches(in: corpus, title: bookTitle, keywords: guofengKeywords)),
            (.animeIllustration, scoreMatches(in: corpus, title: bookTitle, keywords: animeKeywords)),
            (.realisticPortrait, scoreMatches(in: corpus, title: bookTitle, keywords: realisticKeywords)),
            (.chibiCartoon, scoreMatches(in: corpus, title: bookTitle, keywords: chibiKeywords))
        ]
        if let best = scores.max(by: { $0.1 < $1.1 }), best.1 > 0 {
            return best.0
        }
        return .orientalGuofeng
    }

    private nonisolated static func scoreMatches(in corpus: String, title: String, keywords: [String]) -> Int {
        var score = 0
        let lowerTitle = title.lowercased()
        for kw in keywords {
            let k = kw.lowercased()
            if lowerTitle.contains(k) {
                score += 3
            } else if corpus.contains(k) {
                score += 1
            }
        }
        return score
    }

    /// Builds a clean 1:1 head-and-shoulders character portrait prompt (no text, no watermark) plus a safe fallback prompt.
    nonisolated func buildPortraitPrompts(
        characterName: String,
        aliases: String,
        summary: String,
        bookTitle: String
    ) -> (primary: String, fallback: String) {
        let styleDirective: String
        let safeFallback: String
        switch self {
        case .auto, .orientalGuofeng:
            styleDirective = "Traditional Chinese guofeng gongbi ink-and-color portrait illustration, delicate brushwork, elegant classical Chinese attire, refined jade and warm paper lighting, painterly soft background"
            safeFallback = "Minimalist Chinese guofeng ink portrait silhouette of a classical scholar in hanfu, centered head-and-shoulders circular avatar composition, warm rice-paper backdrop, no text, no watermark"
        case .animeIllustration:
            styleDirective = "High-craft modern Chinese xianxia anime digital painting portrait, luminous cel-and-painterly rendering, expressive eyes, flowing robes and subtle ethereal aura, crisp avatar framing"
            safeFallback = "Clean anime-style xianxia cultivator portrait, centered head-and-shoulders avatar framing, soft celadon glow background, no text, no watermark"
        case .realisticPortrait:
            styleDirective = "Cinematic editorial semi-realistic digital portrait, natural studio key light, authentic modern clothing, shallow depth of field, centered head-and-shoulders avatar framing"
            safeFallback = "Editorial cinematic portrait of an East Asian protagonist in subtle neutral attire, soft rim light, clean muted backdrop, centered head-and-shoulders avatar, no text, no watermark"
        case .chibiCartoon:
            styleDirective = "Charming warm cel-shaded chibi cartoon character avatar, soft rounded proportions, cozy storybook palette, clean outlines, expressive friendly face, centered avatar framing"
            safeFallback = "Cute minimalist cel-shaded chibi reader character avatar, warm pastel backdrop, clean outlines, no text, no watermark"
        }

        let cleanSummary = String(summary.trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
        let aliasPart = aliases.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "（别名：\(aliases)）"
        let primary = """
        1:1 square character avatar portrait, centered head-and-shoulders composition, clean uncluttered background, strictly NO text, NO letters, NO watermark, NO frame border.
        Style: \(styleDirective).
        Novel: 《\(bookTitle)》.
        Character: \(characterName)\(aliasPart).
        Traits & identity (spoiler-safe): \(cleanSummary.isEmpty ? "小说重要角色，气质鲜明" : cleanSummary).
        """
        return (primary, safeFallback)
    }
}

struct CharacterAvatarBatchProgress: Equatable, Sendable {
    var completed: Int = 0
    var total: Int = 0
    var currentName: String = ""
    var isRunning: Bool = false
    var message: String = ""
}

/// Manages AI-generated and user-picked character portraits persisted as lightweight 256×256 JPEGs
/// under `Application Support/NovelReader/CharacterAvatars/<characterID>.jpg` (zero SwiftData migration risk).
@Observable
@MainActor
final class CharacterAvatarStore {
    static let shared = CharacterAvatarStore()

    private enum Keys {
        static let globalStyle = "ai.characterAvatar.globalStyle.v1"
        static let bookStyleOverrides = "ai.characterAvatar.bookStyleOverrides.v1"
        static let autoGenerateOnCollect = "ai.characterAvatar.autoGenerateOnCollect.v1"
    }

    private let defaults: UserDefaults
    private let directoryURL: URL
    private let memoryCache = NSCache<NSString, UIImage>()
    @ObservationIgnored private var existingAvatarIDs: Set<UUID> = []
    @ObservationIgnored private var didSeedAvatarIndex = false
    @ObservationIgnored nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?

    var globalStyle: CharacterAvatarArtStyle {
        didSet { defaults.set(globalStyle.rawValue, forKey: Keys.globalStyle) }
    }

    /// Optional per-book art style override (`bookID.uuidString -> CharacterAvatarArtStyle.rawValue`).
    private(set) var bookStyleOverrides: [String: String] = [:]

    /// Opt-in switch (default false) to auto-generate portraits for newly collected characters.
    var autoGenerateOnCollect: Bool {
        didSet { defaults.set(autoGenerateOnCollect, forKey: Keys.autoGenerateOnCollect) }
    }

    private(set) var generatingIDs: Set<UUID> = []
    private(set) var batchProgressByBook: [UUID: CharacterAvatarBatchProgress] = [:]
    private(set) var lastErrorByCharacter: [UUID: String] = [:]
    private(set) var revision: UInt64 = 0

    private var batchTasks: [UUID: Task<Void, Never>] = [:]

    init(defaults: UserDefaults = .standard, directoryURL: URL? = nil) {
        self.defaults = defaults
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directoryURL = base.appendingPathComponent("NovelReader/CharacterAvatars", isDirectory: true)
        }
        self.globalStyle = defaults.string(forKey: Keys.globalStyle)
            .flatMap(CharacterAvatarArtStyle.init(rawValue:)) ?? .auto
        self.bookStyleOverrides = (defaults.dictionary(forKey: Keys.bookStyleOverrides) as? [String: String]) ?? [:]
        self.autoGenerateOnCollect = defaults.bool(forKey: Keys.autoGenerateOnCollect)
        self.memoryCache.countLimit = 120
        self.memoryCache.totalCostLimit = 16 * 1024 * 1024
        self.memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.memoryCache.removeAllObjects()
            }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    private static func decodedByteCost(of image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        let scale = max(1, image.scale)
        return max(1, Int(image.size.width * scale * image.size.height * scale * 4))
    }

    // MARK: - Style Resolution

    func stylePreference(for bookID: UUID) -> CharacterAvatarArtStyle {
        if let raw = bookStyleOverrides[bookID.uuidString],
           let parsed = CharacterAvatarArtStyle(rawValue: raw) {
            return parsed
        }
        return globalStyle
    }

    func setStylePreference(_ style: CharacterAvatarArtStyle, for bookID: UUID) {
        bookStyleOverrides[bookID.uuidString] = style.rawValue
        defaults.set(bookStyleOverrides, forKey: Keys.bookStyleOverrides)
        revision &+= 1
    }

    func clearBookStyleOverride(for bookID: UUID) {
        guard bookStyleOverrides.removeValue(forKey: bookID.uuidString) != nil else { return }
        defaults.set(bookStyleOverrides, forKey: Keys.bookStyleOverrides)
        revision &+= 1
    }

    func resolvedConcreteStyle(
        for bookID: UUID,
        bookTitle: String,
        bookIntro: String = "",
        characterSummary: String = ""
    ) -> CharacterAvatarArtStyle {
        CharacterAvatarArtStyle.resolveStyle(
            preferred: stylePreference(for: bookID),
            bookTitle: bookTitle,
            bookIntro: bookIntro,
            characterSummary: characterSummary
        )
    }

    // MARK: - Disk & Memory Cache

    private func ensureAvatarIndexSeeded() {
        guard !didSeedAvatarIndex else { return }
        didSeedAvatarIndex = true
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in urls where url.pathExtension.lowercased() == "jpg" {
            if let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) {
                existingAvatarIDs.insert(id)
            }
        }
    }

    /// Memory-only lookup safe to call synchronously inside SwiftUI `body`.
    func cachedAvatarImage(for characterID: UUID) -> UIImage? {
        memoryCache.object(forKey: characterID.uuidString as NSString)
    }

    /// Decodes a persisted character portrait off `@MainActor` and caches it in memory.
    func loadAvatarImageAsync(for characterID: UUID) async -> UIImage? {
        let key = characterID.uuidString as NSString
        if let hit = memoryCache.object(forKey: key) {
            return hit
        }
        guard hasAvatar(for: characterID) else { return nil }
        let url = fileURL(for: characterID)
        let decoded = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return UIImage(data: data)
        }.value
        if let decoded {
            memoryCache.setObject(decoded, forKey: key, cost: Self.decodedByteCost(of: decoded))
        }
        return decoded
    }

    func avatarImage(for characterID: UUID) -> UIImage? {
        let key = characterID.uuidString as NSString
        if let hit = memoryCache.object(forKey: key) {
            return hit
        }
        guard hasAvatar(for: characterID) else { return nil }
        let url = fileURL(for: characterID)
        guard let data = try? Data(contentsOf: url),
              let img = UIImage(data: data) else {
            return nil
        }
        memoryCache.setObject(img, forKey: key, cost: Self.decodedByteCost(of: img))
        return img
    }

    func hasAvatar(for characterID: UUID) -> Bool {
        if memoryCache.object(forKey: characterID.uuidString as NSString) != nil {
            return true
        }
        ensureAvatarIndexSeeded()
        return existingAvatarIDs.contains(characterID)
    }

    @discardableResult
    func saveAvatar(_ image: UIImage, for characterID: UUID) -> Bool {
        guard let square = Self.centerCroppedSquare(image, side: 256),
              let jpegData = square.jpegData(compressionQuality: 0.86) else {
            return false
        }
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try jpegData.write(to: fileURL(for: characterID), options: [.atomic])
            memoryCache.setObject(square, forKey: characterID.uuidString as NSString, cost: Self.decodedByteCost(of: square))
            existingAvatarIDs.insert(characterID)
            lastErrorByCharacter.removeValue(forKey: characterID)
            revision &+= 1
            return true
        } catch {
            lastErrorByCharacter[characterID] = "保存头像失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func saveCustomAvatarData(_ data: Data, for characterID: UUID) -> Bool {
        guard let image = UIImage(data: data) else { return false }
        return saveAvatar(image, for: characterID)
    }

    func deleteAvatar(for characterID: UUID) {
        memoryCache.removeObject(forKey: characterID.uuidString as NSString)
        existingAvatarIDs.remove(characterID)
        try? FileManager.default.removeItem(at: fileURL(for: characterID))
        revision &+= 1
    }

    /// Exports persisted character portraits as base64 JPEGs (bounded to keep WebDAV/Time Machine backups lightweight).
    func exportAvatarsBase64(maxTotalBytes: Int = 6 * 1024 * 1024) -> [String: String] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        ) else {
            return [:]
        }
        let sorted = files
            .filter { $0.pathExtension.lowercased() == "jpg" }
            .sorted { lhs, rhs in
                let ld = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rd = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return ld > rd
            }
        var out: [String: String] = [:]
        var total = 0
        for url in sorted {
            let key = url.deletingPathExtension().lastPathComponent
            guard UUID(uuidString: key) != nil,
                  let data = try? Data(contentsOf: url),
                  !data.isEmpty,
                  total + data.count <= maxTotalBytes else { continue }
            out[key] = data.base64EncodedString()
            total += data.count
        }
        return out
    }

    func mergeAvatarsFromBackup(
        _ avatarsBase64: [String: String],
        bookStyleOverrides incomingStyles: [String: String]? = nil,
        globalStyleRaw: String? = nil,
        bookIDMapping: [UUID: UUID] = [:]
    ) {
        if let globalStyleRaw, let style = CharacterAvatarArtStyle(rawValue: globalStyleRaw) {
            globalStyle = style
        }
        if let incomingStyles {
            var changedStyles = false
            for (rawBookID, rawStyle) in incomingStyles {
                let mappedKey: String
                if let uuid = UUID(uuidString: rawBookID), let mapped = bookIDMapping[uuid] {
                    mappedKey = mapped.uuidString
                } else {
                    mappedKey = rawBookID
                }
                if bookStyleOverrides[mappedKey] == nil {
                    bookStyleOverrides[mappedKey] = rawStyle
                    changedStyles = true
                }
            }
            if changedStyles {
                defaults.set(bookStyleOverrides, forKey: Keys.bookStyleOverrides)
            }
        }
        guard !avatarsBase64.isEmpty else { return }
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        var restoredAny = false
        for (rawCharID, b64) in avatarsBase64 {
            guard let charID = UUID(uuidString: rawCharID),
                  !hasAvatar(for: charID),
                  let data = Data(base64Encoded: b64),
                  let img = UIImage(data: data) else { continue }
            let dest = fileURL(for: charID)
            if (try? data.write(to: dest, options: [.atomic])) != nil {
                memoryCache.setObject(img, forKey: charID.uuidString as NSString)
                restoredAny = true
            }
        }
        if restoredAny {
            revision &+= 1
        }
    }

    // MARK: - AI Portrait Generation

    /// Resolves image generation config: prefers explicit `AICoverConfigStore`, falling back to active companion profile if OpenAI/Gemini compatible.
    func resolveImageConfig() -> AICoverResolvedConfig? {
        if let explicit = AICoverConfigStore.shared.resolvedConfig() {
            return explicit
        }
        // Seamless fallback: if user already configured a Gemini or OpenAI AI companion profile, reuse its endpoint & key with default image model.
        let companion = AIReadingCompanionStore.shared
        let profile = companion.activeProfile
        let key = companion.apiKey(for: profile.id).trimmingCharacters(in: .whitespacesAndNewlines)
        let base = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !base.isEmpty else { return nil }
        switch profile.apiProtocol {
        case .geminiNative:
            return AICoverResolvedConfig(
                apiProtocol: .geminiNative,
                baseURL: base,
                modelName: AICoverProviderProtocol.geminiNative.defaultModelName,
                apiKey: key
            )
        case .openAIChatCompletions, .openAIResponses:
            return AICoverResolvedConfig(
                apiProtocol: .openAIImages,
                baseURL: base,
                modelName: AICoverProviderProtocol.openAIImages.defaultModelName,
                apiKey: key
            )
        case .anthropicMessages:
            return nil
        }
    }

    @discardableResult
    func generateAvatar(
        for entry: BookCharacterEntry,
        bookTitle: String,
        bookIntro: String = "",
        explicitStyle: CharacterAvatarArtStyle? = nil
    ) async -> Bool {
        let charID = entry.id
        guard !generatingIDs.contains(charID) else { return false }
        guard let config = resolveImageConfig() else {
            lastErrorByCharacter[charID] = "请先在「书封工坊 → AI 生成」或 AI 伴读中配置支持生图的 OpenAI / Gemini 接口"
            revision &+= 1
            return false
        }

        let preferred = explicitStyle ?? stylePreference(for: entry.bookID)
        let concreteStyle = CharacterAvatarArtStyle.resolveStyle(
            preferred: preferred,
            bookTitle: bookTitle,
            bookIntro: bookIntro,
            characterSummary: entry.summary
        )
        let prompts = concreteStyle.buildPortraitPrompts(
            characterName: entry.name,
            aliases: entry.aliases,
            summary: entry.summary,
            bookTitle: bookTitle
        )

        generatingIDs.insert(charID)
        lastErrorByCharacter.removeValue(forKey: charID)
        revision &+= 1
        defer {
            generatingIDs.remove(charID)
            revision &+= 1
        }

        do {
            let image = try await BookCoverStudioService.generateAICoverArtwork(
                prompt: prompts.primary,
                styleOnlyFallbackPrompt: prompts.fallback,
                config: config,
                openAISize: "1024x1024"
            )
            return saveAvatar(image, for: charID)
        } catch {
            lastErrorByCharacter[charID] = error.localizedDescription
            return false
        }
    }

    /// Generates portraits serially for characters without avatars (cancellable, keeps cost predictable).
    func generateMissingAvatars(
        for entries: [BookCharacterEntry],
        bookID: UUID,
        bookTitle: String,
        bookIntro: String = "",
        maxCount: Int = 12
    ) {
        if batchProgressByBook[bookID]?.isRunning == true { return }
        let missing = entries.filter { !hasAvatar(for: $0.id) }.prefix(max(1, maxCount))
        guard !missing.isEmpty else {
            batchProgressByBook[bookID] = CharacterAvatarBatchProgress(
                completed: 0,
                total: 0,
                isRunning: false,
                message: "当前人物均已有头像"
            )
            return
        }
        guard resolveImageConfig() != nil else {
            batchProgressByBook[bookID] = CharacterAvatarBatchProgress(
                completed: 0,
                total: missing.count,
                isRunning: false,
                message: "请先在书封工坊或 AI 设置中配置 OpenAI / Gemini 生图接口"
            )
            return
        }

        let targets = Array(missing)
        batchProgressByBook[bookID] = CharacterAvatarBatchProgress(
            completed: 0,
            total: targets.count,
            currentName: targets.first?.name ?? "",
            isRunning: true,
            message: "准备生成 \(targets.count) 位角色头像…"
        )

        batchTasks[bookID]?.cancel()
        batchTasks[bookID] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.batchTasks.removeValue(forKey: bookID) }

            var succeeded = 0
            var failed = 0
            for (index, entry) in targets.enumerated() {
                if Task.isCancelled { break }
                self.batchProgressByBook[bookID] = CharacterAvatarBatchProgress(
                    completed: index,
                    total: targets.count,
                    currentName: entry.name,
                    isRunning: true,
                    message: "正在绘制「\(entry.name)」(\(index + 1)/\(targets.count))…"
                )
                let ok = await self.generateAvatar(for: entry, bookTitle: bookTitle, bookIntro: bookIntro)
                if ok { succeeded += 1 } else { failed += 1 }
            }

            let cancelled = Task.isCancelled
            let summary: String
            if cancelled {
                summary = "已取消，已完成 \(succeeded) 位头像"
            } else if failed == 0 {
                summary = "已为 \(succeeded) 位角色生成头像"
            } else {
                summary = "完成 \(succeeded) 位，\(failed) 位失败"
            }
            self.batchProgressByBook[bookID] = CharacterAvatarBatchProgress(
                completed: succeeded,
                total: targets.count,
                currentName: "",
                isRunning: false,
                message: summary
            )
        }
    }

    func cancelBatch(bookID: UUID) {
        batchTasks[bookID]?.cancel()
        batchTasks.removeValue(forKey: bookID)
        if var p = batchProgressByBook[bookID], p.isRunning {
            p.isRunning = false
            p.message = "已取消批量生成"
            batchProgressByBook[bookID] = p
        }
    }

    private func fileURL(for characterID: UUID) -> URL {
        directoryURL.appendingPathComponent("\(characterID.uuidString).jpg")
    }

    private nonisolated static func centerCroppedSquare(_ image: UIImage, side: CGFloat) -> UIImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let minEdge = min(size.width, size.height)
        let scale = side / minEdge
        let drawW = size.width * scale
        let drawH = size.height * scale
        let origin = CGPoint(x: (side - drawW) / 2, y: (side - drawH) / 2)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: CGSize(width: drawW, height: drawH)))
        }
    }
}

// MARK: - Reusable Circular Character Avatar View

/// Displays a character's AI-generated / custom portrait, loading ring while generating,
/// or a deterministic calm initial seal when no portrait exists yet.
struct CharacterAvatarView: View {
    let characterID: UUID
    let name: String
    let size: CGFloat
    let palette: AppSkinPalette
    var isHighlighted: Bool = false

    @State private var store = CharacterAvatarStore.shared
    @State private var loadedImage: UIImage? = nil

    var body: some View {
        let rev = store.revision
        let image = store.cachedAvatarImage(for: characterID) ?? (store.hasAvatar(for: characterID) ? loadedImage : nil)
        let isGenerating = store.generatingIDs.contains(characterID)

        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                Circle()
                    .fill(isHighlighted ? palette.accent : palette.accent.opacity(palette.isDarkAppearance ? 0.22 : 0.12))
                    .frame(width: size, height: size)
                Text(String(name.prefix(1)))
                    .font(.bookSerif(size: max(12, size * 0.40), weight: .bold))
                    .foregroundStyle(isHighlighted ? palette.primaryButtonFg : palette.accent)
            }

            if isGenerating {
                Circle()
                    .fill(palette.cardSurface.opacity(0.72))
                    .frame(width: size, height: size)
                ProgressView()
                    .controlSize(.mini)
                    .tint(palette.accent)
            }
        }
        .frame(width: size, height: size)
        .overlay(
            Circle().strokeBorder(
                isHighlighted ? palette.accent : palette.cardBorder,
                lineWidth: isHighlighted ? 1.8 : 0.8
            )
        )
        .task(id: "\(characterID.uuidString)-\(rev)") {
            guard store.hasAvatar(for: characterID) else {
                loadedImage = nil
                return
            }
            if let cached = store.cachedAvatarImage(for: characterID) {
                loadedImage = cached
                return
            }
            loadedImage = await store.loadAvatarImageAsync(for: characterID)
        }
    }
}

/// Compact sheet for configuring a single character's avatar (choose art style, AI generate, pick from Photos, or clear).
struct CharacterAvatarStudioSheet: View {
    @Environment(\.dismiss) private var dismiss

    let entry: BookCharacterEntry
    let bookTitle: String
    let bookIntro: String
    let palette: AppSkinPalette

    @State private var store = CharacterAvatarStore.shared
    @State private var coverConfig = AICoverConfigStore.shared
    @State private var selectedStyle: CharacterAvatarArtStyle = .auto
    @State private var showAPIConfig = false
    @State private var pickedPhoto: PhotosPickerItem? = nil
    @State private var statusHint: String? = nil

    private var effectiveStyle: CharacterAvatarArtStyle {
        CharacterAvatarArtStyle.resolveStyle(
            preferred: selectedStyle,
            bookTitle: bookTitle,
            bookIntro: bookIntro,
            characterSummary: entry.summary
        )
    }

    private var isGenerating: Bool {
        store.generatingIDs.contains(entry.id)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 10) {
                        CharacterAvatarView(
                            characterID: entry.id,
                            name: entry.name,
                            size: 108,
                            palette: palette,
                            isHighlighted: true
                        )
                        Text(entry.name)
                            .font(.bookSerif(size: 18, weight: .semibold))
                            .foregroundStyle(palette.inkPrimary)
                        if !entry.summary.isEmpty {
                            Text(entry.summary)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .multilineTextAlignment(.center)
                                .lineLimit(3)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .studyCard(palette, cornerRadius: 18)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("生成画风")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                            if selectedStyle == .auto {
                                Text("自动识别：\(effectiveStyle.displayName)")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(palette.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(palette.accent.opacity(0.10), in: Capsule())
                            }
                            Spacer(minLength: 0)
                        }

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(CharacterAvatarArtStyle.allCases) { style in
                                let active = selectedStyle == style
                                Button {
                                    selectedStyle = style
                                    store.setStylePreference(style, for: entry.bookID)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: style.systemImage)
                                            .font(.caption)
                                            .foregroundStyle(active ? palette.primaryButtonFg : palette.accent)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(style.displayName)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(active ? palette.primaryButtonFg : palette.inkPrimary)
                                            Text(style.shortHint)
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(active ? palette.primaryButtonFg.opacity(0.85) : palette.inkMuted)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 9)
                                    .background(
                                        active ? palette.accent : palette.cardElevated,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 16)

                    AICoverConfigCard(
                        config: coverConfig,
                        showConfigPanel: $showAPIConfig,
                        palette: palette,
                        fallbackStatusText: store.resolveImageConfig().map { "复用伴读 · \($0.modelName)" }
                    )

                    VStack(spacing: 10) {
                        Button {
                            Task {
                                statusHint = nil
                                let ok = await store.generateAvatar(
                                    for: entry,
                                    bookTitle: bookTitle,
                                    bookIntro: bookIntro,
                                    explicitStyle: selectedStyle
                                )
                                let err = store.lastErrorByCharacter[entry.id]
                                statusHint = ok ? "已按「\(effectiveStyle.displayName)」生成角色头像" : err
                                if !ok, let err, err.contains("404") || err.contains("配置") {
                                    withAnimation(AppMotion.snappy) {
                                        showAPIConfig = true
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if isGenerating {
                                    ProgressView().controlSize(.mini).tint(palette.primaryButtonFg)
                                } else {
                                    Image(systemName: "sparkles")
                                }
                                Text(isGenerating ? "正在绘制角色头像…" : "AI 生成头像（\(effectiveStyle.displayName)）")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 46)
                            .background(palette.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(isGenerating)

                        HStack(spacing: 10) {
                            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                                Label("相册自选", systemImage: "photo.on.rectangle")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 44)
                                    .background(palette.accent.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)

                            if store.hasAvatar(for: entry.id) {
                                Button(role: .destructive) {
                                    store.deleteAvatar(for: entry.id)
                                    statusHint = "已恢复默认姓名印章"
                                } label: {
                                    Label("清除头像", systemImage: "trash")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(palette.inkSecondary)
                                        .frame(maxWidth: .infinity)
                                        .frame(minHeight: 44)
                                        .background(palette.cardElevated, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if let msg = statusHint ?? store.lastErrorByCharacter[entry.id] {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studyCard(palette, cornerRadius: 12)
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("角色头像")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
            .onAppear {
                selectedStyle = store.stylePreference(for: entry.bookID)
            }
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       store.saveCustomAvatarData(data, for: entry.id) {
                        statusHint = "已应用相册头像"
                    } else {
                        statusHint = "读取图片失败"
                    }
                    pickedPhoto = nil
                }
            }
        }
    }
}
