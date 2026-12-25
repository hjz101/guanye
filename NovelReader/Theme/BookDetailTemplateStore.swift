import Foundation
import Observation

// MARK: - Reusable Book Detail Template Model & Persistent Library

struct BookDetailTemplate: Identifiable, Codable, Hashable, Sendable {
    static let formatTag = "guanye.bookDetailTemplate.v1"

    let id: UUID
    var name: String
    var tagline: String
    var isBuiltIn: Bool
    var config: BookDetailThemeConfig
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        tagline: String = "",
        isBuiltIn: Bool = false,
        config: BookDetailThemeConfig,
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.isBuiltIn = isBuiltIn
        self.config = config
        self.createdAt = createdAt
    }

    var usesHTMLCard: Bool { config.hasHTMLTemplate }
    var badgeLabel: String { usesHTMLCard ? "HTML 卡片" : "纯原生" }
}

// MARK: - Portable Export Envelope & Multi-Shape AI JSON Importer

struct BookDetailTemplateExportEnvelope: Codable, Sendable {
    var format: String = BookDetailTemplate.formatTag
    var name: String
    var tagline: String
    var config: BookDetailThemeConfig
}

enum BookDetailTemplateImportError: LocalizedError {
    case emptyInput
    case invalidJSON
    case unrecognizedFormat

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "内容为空，请粘贴书籍详情页模板 JSON"
        case .invalidJSON:
            return "JSON 格式不合法，请检查括号与引号（支持直接粘贴 AI Markdown 代码块）"
        case .unrecognizedFormat:
            return "未识别到书籍详情页模板字段（需要包含 config / customCSS / htmlTemplate / layoutStyle 之一）"
        }
    }
}

enum BookDetailTemplateImportParser {
    /// Parses one or multiple templates from pasted text (automatically strips Markdown ```json fences).
    static func parse(from rawText: String, defaultName: String = "导入的详情页") throws -> [BookDetailTemplate] {
        let stripped = stripMarkdownCodeFences(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else { throw BookDetailTemplateImportError.emptyInput }
        guard let data = stripped.data(using: .utf8) else { throw BookDetailTemplateImportError.invalidJSON }
        return try parse(from: data, defaultName: defaultName)
    }

    /// Parses one or multiple templates from raw UTF-8 JSON bytes.
    /// Supports:
    /// 1. Single envelope `{ "format": "guanye.bookDetailTemplate.v1", "name": "...", "config": { ... } }`
    /// 2. Batch wrapper `{ "templates": [ ... ] }` or `{ "bookDetailTemplates": [ ... ] }`
    /// 3. Top-level array `[ { ... }, { ... } ]`
    /// 4. Flat object `{ "name": "...", "layoutStyle": "...", "customCSS": "...", "htmlTemplate": "..." }`
    static func parse(from data: Data, defaultName: String = "导入的详情页") throws -> [BookDetailTemplate] {
        let cleanedData: Data
        if let rawStr = String(data: data, encoding: .utf8) {
            let stripped = stripMarkdownCodeFences(rawStr).trimmingCharacters(in: .whitespacesAndNewlines)
            cleanedData = stripped.data(using: .utf8) ?? data
        } else {
            cleanedData = data
        }

        guard let jsonAny = try? JSONSerialization.jsonObject(with: cleanedData) else {
            throw BookDetailTemplateImportError.invalidJSON
        }

        if let arr = jsonAny as? [[String: Any]] {
            let items = arr.enumerated().compactMap { idx, dict in
                decodeSingleObject(dict, fallbackName: arr.count > 1 ? "\(defaultName) \(idx + 1)" : defaultName)
            }
            guard !items.isEmpty else { throw BookDetailTemplateImportError.unrecognizedFormat }
            return items
        }

        if let dict = jsonAny as? [String: Any] {
            // Reject full ThemePack JSON so AppFileImport routes ThemePack properly.
            if dict["chrome"] != nil || dict["readerPaper"] != nil || dict["baseSkin"] != nil || dict["surfaceTokens"] != nil {
                throw BookDetailTemplateImportError.unrecognizedFormat
            }
            if let list = (dict["templates"] as? [[String: Any]]) ?? (dict["bookDetailTemplates"] as? [[String: Any]]) {
                let items = list.enumerated().compactMap { idx, item in
                    decodeSingleObject(item, fallbackName: list.count > 1 ? "\(defaultName) \(idx + 1)" : defaultName)
                }
                guard !items.isEmpty else { throw BookDetailTemplateImportError.unrecognizedFormat }
                return items
            }
            if let single = decodeSingleObject(dict, fallbackName: defaultName) {
                return [single]
            }
        }

        throw BookDetailTemplateImportError.unrecognizedFormat
    }

    /// Lightweight content sniff used by `AppFileImport` to classify generic `.json` files safely.
    static func looksLikeBookDetailTemplateJSON(_ parsedAny: Any?) -> Bool {
        func dictMatches(_ d: [String: Any]) -> Bool {
            if d["chrome"] != nil || d["readerPaper"] != nil || d["baseSkin"] != nil || d["surfaceTokens"] != nil {
                return false
            }
            if let fmt = d["format"] as? String, fmt.lowercased().contains("bookdetailtemplate") {
                return true
            }
            if d["bookDetailTemplates"] is [[String: Any]] { return true }
            if let arr = d["templates"] as? [[String: Any]], let first = arr.first {
                return dictMatches(first)
            }
            if let cfg = (d["config"] as? [String: Any]) ?? (d["bookDetail"] as? [String: Any]) {
                return cfg["customCSS"] != nil || cfg["htmlTemplate"] != nil || cfg["layoutStyle"] != nil || cfg["tocPreviewCount"] != nil
            }
            return d["customCSS"] != nil || d["htmlTemplate"] != nil || d["layoutStyle"] != nil
        }

        if let d = parsedAny as? [String: Any] {
            return dictMatches(d)
        }
        if let arr = parsedAny as? [[String: Any]], !arr.isEmpty {
            return arr.allSatisfy(dictMatches)
        }
        return false
    }

    private static func decodeSingleObject(_ dict: [String: Any], fallbackName: String) -> BookDetailTemplate? {
        if dict["chrome"] != nil || dict["readerPaper"] != nil || dict["baseSkin"] != nil {
            return nil
        }
        let configDict: [String: Any]
        if let nested = (dict["config"] as? [String: Any]) ?? (dict["bookDetail"] as? [String: Any]) {
            configDict = nested
        } else if dict["customCSS"] != nil || dict["htmlTemplate"] != nil || dict["layoutStyle"] != nil || dict["tocPreviewCount"] != nil {
            configDict = dict
        } else {
            return nil
        }

        guard let configData = try? JSONSerialization.data(withJSONObject: configDict),
              let config = try? JSONDecoder().decode(BookDetailThemeConfig.self, from: configData) else {
            return nil
        }
        // Require at least one explicit template field so empty dictionaries never sneak in.
        let hasSignal = configDict["customCSS"] != nil
            || configDict["htmlTemplate"] != nil
            || configDict["layoutStyle"] != nil
            || configDict["showWordCount"] != nil
            || configDict["tocPreviewCount"] != nil
        guard hasSignal else { return nil }

        let rawName = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = rawName.isEmpty ? fallbackName : String(rawName.prefix(24))
        let rawTagline = (dict["tagline"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let tagline = rawTagline.isEmpty
            ? (config.hasHTMLTemplate ? "自定义 HTML 详情卡" : "原生 \(config.layoutStyle.displayName)")
            : String(rawTagline.prefix(36))

        return BookDetailTemplate(
            id: UUID(),
            name: name,
            tagline: tagline,
            isBuiltIn: false,
            config: config,
            createdAt: .now
        )
    }

    private static func stripMarkdownCodeFences(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: #"```(?:json)?\s*([\s\S]*?)```"#, options: .regularExpression) {
            let block = String(trimmed[range])
            let inner = block
                .replacingOccurrences(of: #"^```(?:json)?\s*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
            return inner.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }
}

// MARK: - Persistent Store

@MainActor
@Observable
final class BookDetailTemplateStore {
    static let shared = BookDetailTemplateStore()

    private(set) var userTemplates: [BookDetailTemplate] = []
    private let storageURL: URL

    var allTemplates: [BookDetailTemplate] {
        Self.builtInTemplates + userTemplates
    }

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.storageURL = docs
                .appendingPathComponent("BookDetailTemplates", isDirectory: true)
                .appendingPathComponent("templates.json")
        }
        loadFromDisk()
    }

    func matchingTemplateID(for config: BookDetailThemeConfig) -> UUID? {
        allTemplates.first(where: { $0.config == config })?.id
    }

    @discardableResult
    func saveNewTemplate(name: String, tagline: String = "", config: BookDetailThemeConfig) -> BookDetailTemplate {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "自定义详情页 \(userTemplates.count + 1)" : String(cleanName.prefix(24))
        let cleanTag = tagline.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTag = cleanTag.isEmpty
            ? (config.hasHTMLTemplate ? "自定义 HTML 详情卡" : "原生 \(config.layoutStyle.displayName)")
            : String(cleanTag.prefix(36))

        let item = BookDetailTemplate(
            id: UUID(),
            name: finalName,
            tagline: finalTag,
            isBuiltIn: false,
            config: config,
            createdAt: .now
        )
        userTemplates.insert(item, at: 0)
        persistToDisk()
        return item
    }

    /// Imports a template from backup while preserving its original `id` so repeated restores stay idempotent.
    func importRestoredTemplate(_ template: BookDetailTemplate) {
        guard !userTemplates.contains(where: { $0.id == template.id }) else { return }
        var restored = template
        restored.isBuiltIn = false
        userTemplates.insert(restored, at: 0)
        persistToDisk()
    }

    @discardableResult
    func duplicateTemplate(_ template: BookDetailTemplate) -> BookDetailTemplate {
        saveNewTemplate(
            name: "\(template.name) 副本",
            tagline: template.tagline,
            config: template.config
        )
    }

    func renameTemplate(id: UUID, newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = userTemplates.firstIndex(where: { $0.id == id }) else { return }
        userTemplates[idx].name = String(clean.prefix(24))
        persistToDisk()
    }

    func deleteTemplate(id: UUID) {
        guard let idx = userTemplates.firstIndex(where: { $0.id == id }) else { return }
        userTemplates.remove(at: idx)
        persistToDisk()
    }

    @discardableResult
    func importTemplates(from rawText: String, defaultName: String = "导入的详情页") throws -> [BookDetailTemplate] {
        let parsed = try BookDetailTemplateImportParser.parse(from: rawText, defaultName: defaultName)
        for item in parsed.reversed() {
            userTemplates.insert(item, at: 0)
        }
        persistToDisk()
        return parsed
    }

    @discardableResult
    func importTemplates(from data: Data, defaultName: String = "导入的详情页") throws -> [BookDetailTemplate] {
        let parsed = try BookDetailTemplateImportParser.parse(from: data, defaultName: defaultName)
        for item in parsed.reversed() {
            userTemplates.insert(item, at: 0)
        }
        persistToDisk()
        return parsed
    }

    func exportJSONData(for template: BookDetailTemplate) throws -> Data {
        let envelope = BookDetailTemplateExportEnvelope(
            name: template.name,
            tagline: template.tagline,
            config: template.config
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    func exportTempFileURL(for template: BookDetailTemplate) throws -> URL {
        let data = try exportJSONData(for: template)
        let safe = template.name
            .replacingOccurrences(of: #"[/\\:*?"<>|]"#, with: "_", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let filename = "\(safe.isEmpty ? "book-detail" : safe).guanyedetail.json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([BookDetailTemplate].self, from: data) else {
            userTemplates = []
            return
        }
        userTemplates = decoded.map { item in
            var copy = item
            copy.isBuiltIn = false
            return copy
        }
    }

    private func persistToDisk() {
        do {
            let dir = storageURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(userTemplates)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            // Best-effort disk write; keep in-memory state intact.
        }
    }
}

// MARK: - 4 Built-In Curated Book Detail Presets

extension BookDetailTemplateStore {
    static let builtInTemplates: [BookDetailTemplate] = [
        // 1. 松墨藏书票 · 东方国风
        BookDetailTemplate(
            id: UUID(uuidString: "A1000001-0001-4001-8001-000000000001")!,
            name: "松墨藏书票",
            tagline: "东方宣纸 · 朱砂篆印",
            isBuiltIn: true,
            config: BookDetailThemeConfig(
                layoutStyle: .centered,
                autoPreloadTOC: true,
                enableAICharacters: true,
                introLineLimit: 4,
                tocPreviewCount: 3,
                customCSS: """
                .bd-page {
                  --layout: centered;
                  --intro-lines: 4;
                  --toc-preview-count: 3;
                  --html-height: 268px;
                }
                .bd-hero { display: none; }
                .bd-tags { display: none; }
                .bd-custom-card { order: 1; height: 268px; }
                .bd-metrics { order: 2; }
                .bd-toc { order: 3; }
                .bd-intro { order: 4; }
                .bd-comments { order: 5; }
                .bd-characters { order: 6; }
                .bd-sources { order: 7; }
                .bd-card { border-radius: 20px; border: 1px solid rgba(139, 74, 58, 0.16); }
                .dark .bd-card { border: 1px solid rgba(224, 178, 152, 0.18); }

                .ex-card {
                  position: relative; height: 100%; box-sizing: border-box; padding: 16px;
                  border-radius: 22px; overflow: hidden;
                  background: linear-gradient(145deg, color-mix(in srgb, var(--card-bg) 94%, #F6EFE4), color-mix(in srgb, var(--card-bg) 82%, var(--accent) 8%));
                  border: 1px solid color-mix(in srgb, var(--accent) 22%, var(--border));
                  display: flex; flex-direction: column; justify-content: space-between;
                }
                .dark .ex-card {
                  background: linear-gradient(145deg, color-mix(in srgb, var(--card-bg) 94%, #101614), color-mix(in srgb, var(--card-bg) 85%, var(--accent) 12%));
                }
                .ex-branch { position: absolute; top: -4px; right: -4px; width: 126px; height: 96px; opacity: 0.92; pointer-events: none; }
                .ex-top { display: flex; gap: 14px; align-items: center; position: relative; z-index: 1; }
                .ex-cov-wrap {
                  width: 84px; height: 118px; flex-shrink: 0; border-radius: 10px; position: relative; overflow: hidden;
                  box-shadow: 0 10px 22px rgba(24, 18, 14, 0.22), inset 2px 0 0 rgba(255,255,255,0.35);
                  background: color-mix(in srgb, var(--accent) 12%, var(--border));
                }
                .ex-cov { width: 100%; height: 100%; object-fit: cover; display: block; }
                .ex-cov[src=""] { display: none; }
                .ex-meta { min-width: 0; flex: 1; display: flex; flex-direction: column; gap: 6px; padding-right: 10px; }
                .ex-rank {
                  display: inline-flex; align-items: center; align-self: flex-start; gap: 4px;
                  font-size: 10.5px; font-weight: 600; color: var(--accent);
                  background: color-mix(in srgb, var(--accent) 12%, transparent);
                  border: 0.8px solid color-mix(in srgb, var(--accent) 28%, transparent);
                  padding: 2px 8px; border-radius: 99px;
                }
                .ex-rank:empty { display: none; }
                .ex-title {
                  font-family: "Songti SC", "STSong", serif; font-size: 19px; font-weight: 700;
                  color: var(--ink); line-height: 1.25; display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden;
                }
                .ex-author { font-size: 12px; color: var(--ink-secondary); display: flex; flex-wrap: wrap; gap: 6px; align-items: center; }
                .ex-pill {
                  font-size: 10.5px; padding: 1px 7px; border-radius: 99px;
                  background: color-mix(in srgb, var(--ink) 7%, transparent); color: var(--ink-secondary);
                }
                .ex-pill:empty { display: none; }
                .ex-tags { display: flex; gap: 6px; flex-wrap: nowrap; overflow: hidden; margin-top: 2px; }
                .bd-tag {
                  font-size: 10px; padding: 2px 8px; border-radius: 6px; white-space: nowrap;
                  color: var(--ink-secondary); border: 0.7px solid color-mix(in srgb, var(--border) 85%, transparent);
                  background: color-mix(in srgb, var(--card-bg) 70%, transparent);
                }
                .ex-foot {
                  position: relative; z-index: 1; display: flex; align-items: center; gap: 8px;
                  padding: 8px 11px; border-radius: 12px;
                  background: color-mix(in srgb, var(--ink) 4.5%, transparent);
                  border-left: 2.5px solid var(--accent);
                }
                .ex-seal {
                  font-family: "Songti SC", serif; font-size: 10px; font-weight: 700; color: #FFF8F0;
                  background: var(--accent); padding: 2px 5px; border-radius: 4px; flex-shrink: 0;
                }
                .ex-latest { font-size: 11.5px; color: var(--ink-secondary); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; flex: 1; }
                .ex-latest:empty::after { content: "进入目录查看章节更新"; opacity: 0.7; }
                """,
                htmlTemplate: """
                <div class="ex-card">
                  <svg class="ex-branch" viewBox="0 0 140 106" fill="none">
                    <path d="M138 14 C112 22, 92 34, 62 46 C44 53, 28 54, 16 62" stroke="#5A463B" stroke-width="2.4" stroke-linecap="round"/>
                    <path d="M98 30 C92 18, 82 12, 70 10" stroke="#5A463B" stroke-width="1.6" stroke-linecap="round"/>
                    <path d="M74 41 C68 56, 58 66, 46 72" stroke="#5A463B" stroke-width="1.4" stroke-linecap="round"/>
                    <g stroke="#3F6556" stroke-width="1.3" stroke-linecap="round">
                      <path d="M118 20 L108 8 M118 20 L122 6 M118 20 L132 10 M118 20 L114 32"/>
                      <path d="M70 10 L58 4 M70 10 L66 1 M70 10 L79 2 M70 10 L58 18"/>
                      <path d="M46 72 L34 68 M46 72 L38 80 M46 72 L52 84 M46 72 L60 76"/>
                    </g>
                    <g>
                      <circle cx="90" cy="24" r="5.2" fill="#D86B5E" opacity="0.92"/>
                      <circle cx="94" cy="20" r="3.6" fill="#E88B7E"/>
                      <circle cx="91" cy="23" r="1.4" fill="#F8DF9C"/>
                      <circle cx="62" cy="46" r="4.6" fill="#C9564A" opacity="0.9"/>
                      <circle cx="62" cy="46" r="1.3" fill="#F8DF9C"/>
                      <circle cx="34" cy="56" r="3.4" fill="#E28477" opacity="0.88"/>
                    </g>
                    <rect x="108" y="54" width="20" height="28" rx="3" fill="#B53E32" opacity="0.88"/>
                    <rect x="110.5" y="56.5" width="15" height="23" rx="1.8" stroke="#F8E7D8" stroke-width="1"/>
                    <text x="118" y="66.5" text-anchor="middle" fill="#F8E7D8" font-size="7.5" font-family="Songti SC, serif">藏</text>
                    <text x="118" y="76" text-anchor="middle" fill="#F8E7D8" font-size="7.5" font-family="Songti SC, serif">书</text>
                  </svg>
                  <div class="ex-top">
                    <div class="ex-cov-wrap"><img class="ex-cov" src="{{coverDataURL}}" alt=""></div>
                    <div class="ex-meta">
                      <div class="ex-rank">{{rankBadge}}</div>
                      <div class="ex-title">{{title}}</div>
                      <div class="ex-author">
                        <span>{{author}}</span>
                        <span class="ex-pill">{{wordCount}}</span>
                        <span class="ex-pill">{{status}}</span>
                      </div>
                      <div class="ex-tags">{{tagsHtml}}</div>
                    </div>
                  </div>
                  <div class="ex-foot">
                    <span class="ex-seal">最新</span>
                    <span class="ex-latest">{{latestChapter}}</span>
                  </div>
                </div>
                """,
                htmlHeight: 268
            )
        ),

        // 2. 精装追更画报 · 起点高信息密度风
        BookDetailTemplate(
            id: UUID(uuidString: "A1000001-0001-4001-8001-000000000002")!,
            name: "精装追更画报",
            tagline: "金冠榜单 · 追更优先",
            isBuiltIn: true,
            config: BookDetailThemeConfig(
                layoutStyle: .bento,
                autoPreloadTOC: true,
                enableAICharacters: true,
                introLineLimit: 5,
                tocPreviewCount: 4,
                customCSS: """
                .bd-page {
                  --layout: bento;
                  --intro-lines: 5;
                  --toc-preview-count: 4;
                  --html-height: 168px;
                }
                .bd-hero { display: none; }
                .bd-custom-card { order: 1; height: 168px; }
                .bd-metrics { order: 2; }
                .bd-toc { order: 3; }
                .bd-comments { order: 4; }
                .bd-intro { order: 5; }
                .bd-tags { order: 6; }
                .bd-characters { order: 7; }
                .bd-sources { order: 8; }
                .bd-card { border-radius: 18px; }
                .bd-rank-badge { background: #FFF3D6; color: #A66200; }
                .dark .bd-rank-badge { background: rgba(245, 185, 76, 0.2); color: #FFD27D; }

                .mag-card {
                  position: relative; height: 100%; box-sizing: border-box; padding: 14px 16px;
                  border-radius: 20px; overflow: hidden;
                  background: linear-gradient(135deg, color-mix(in srgb, var(--accent) 14%, var(--card-bg)), var(--card-bg) 62%);
                  border: 1px solid color-mix(in srgb, var(--accent) 26%, var(--border));
                  display: flex; gap: 14px; align-items: center;
                }
                .mag-glow {
                  position: absolute; top: -32px; right: -26px; width: 132px; height: 132px; border-radius: 50%;
                  background: radial-gradient(circle, color-mix(in srgb, var(--accent) 28%, transparent), transparent 70%);
                  pointer-events: none;
                }
                .mag-cov-box {
                  width: 92px; height: 128px; flex-shrink: 0; border-radius: 11px; overflow: hidden;
                  box-shadow: 0 10px 22px rgba(0, 0, 0, 0.22);
                  background: color-mix(in srgb, var(--accent) 14%, var(--border));
                }
                .mag-cov { width: 100%; height: 100%; object-fit: cover; display: block; }
                .mag-cov[src=""] { display: none; }
                .mag-body { min-width: 0; flex: 1; display: flex; flex-direction: column; gap: 6px; position: relative; z-index: 1; }
                .mag-head { display: flex; align-items: center; gap: 6px; }
                .mag-crown { width: 18px; height: 18px; flex-shrink: 0; }
                .mag-rank {
                  font-size: 11px; font-weight: 700; color: #B46900;
                  background: linear-gradient(90deg, rgba(255, 206, 84, 0.28), rgba(255, 168, 52, 0.14));
                  padding: 2px 8px; border-radius: 99px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
                }
                .dark .mag-rank { color: #FFD479; }
                .mag-rank:empty { display: none; }
                .mag-title {
                  font-size: 19px; font-weight: 800; color: var(--ink); line-height: 1.22; letter-spacing: -0.2px;
                  display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden;
                }
                .mag-sub { font-size: 12px; color: var(--ink-secondary); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
                .mag-bar {
                  margin-top: 2px; display: flex; align-items: center; gap: 6px;
                  font-size: 11px; color: var(--ink); padding: 6px 10px; border-radius: 10px;
                  background: color-mix(in srgb, var(--card-bg) 76%, var(--ink) 6%);
                }
                .mag-dot { width: 6px; height: 6px; border-radius: 50%; background: var(--accent); flex-shrink: 0; }
                .mag-ch { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; flex: 1; }
                """,
                htmlTemplate: """
                <div class="mag-card">
                  <div class="mag-glow"></div>
                  <div class="mag-cov-box"><img class="mag-cov" src="{{coverDataURL}}" alt=""></div>
                  <div class="mag-body">
                    <div class="mag-head">
                      <svg class="mag-crown" viewBox="0 0 24 24" fill="none">
                        <path d="M3 17 L5 7 L9.5 11.5 L12 5 L14.5 11.5 L19 7 L21 17 Z" fill="#F5A623" stroke="#C97A00" stroke-width="1.2" stroke-linejoin="round"/>
                        <rect x="4" y="18.2" width="16" height="2.4" rx="1.2" fill="#E08B12"/>
                        <circle cx="12" cy="4.2" r="1.5" fill="#FFE082"/>
                      </svg>
                      <div class="mag-rank">{{rankBadge}}</div>
                    </div>
                    <div class="mag-title">{{title}}</div>
                    <div class="mag-sub">{{author}} · {{sourceName}} · {{chapterCount}}</div>
                    <div class="mag-bar">
                      <span class="mag-dot"></span>
                      <span class="mag-ch">{{latestChapter}}</span>
                    </div>
                  </div>
                </div>
                """,
                htmlHeight: 168
            )
        ),

        // 3. 手帐拼贴票根 · 奶油软萌风
        BookDetailTemplate(
            id: UUID(uuidString: "A1000001-0001-4001-8001-000000000003")!,
            name: "手帐拼贴票根",
            tagline: "拍立得书封 · 云朵星月",
            isBuiltIn: true,
            config: BookDetailThemeConfig(
                layoutStyle: .centered,
                autoPreloadTOC: true,
                enableAICharacters: true,
                introLineLimit: 4,
                tocPreviewCount: 2,
                customCSS: """
                .bd-page {
                  --layout: centered;
                  --intro-lines: 4;
                  --toc-preview-count: 2;
                  --html-height: 248px;
                }
                .bd-hero { display: none; }
                .bd-tags { display: none; }
                .bd-custom-card { order: 1; height: 248px; }
                .bd-metrics { order: 2; }
                .bd-intro { order: 3; }
                .bd-toc { order: 4; }
                .bd-characters { order: 5; }
                .bd-comments { order: 6; }
                .bd-sources { order: 7; }
                .bd-card { border-radius: 26px; border: 1.2px solid rgba(120, 165, 220, 0.22); }
                .dark .bd-card { border: 1.2px solid rgba(155, 200, 255, 0.2); }

                .tk-wrap {
                  position: relative; height: 100%; box-sizing: border-box; padding: 16px 18px;
                  border-radius: 26px; overflow: hidden;
                  background: linear-gradient(155deg, color-mix(in srgb, var(--card-bg) 96%, #FFF8FA), color-mix(in srgb, var(--accent) 11%, var(--card-bg)));
                  border: 1.5px dashed color-mix(in srgb, var(--accent) 34%, var(--border));
                  display: flex; flex-direction: column; justify-content: space-between;
                }
                .tk-cloud { position: absolute; right: 10px; top: 8px; width: 78px; height: 56px; pointer-events: none; opacity: 0.94; }
                .tk-tape {
                  position: absolute; top: 8px; left: 32px; width: 46px; height: 12px; border-radius: 3px;
                  background: color-mix(in srgb, var(--accent) 26%, transparent); transform: rotate(-6deg); pointer-events: none;
                }
                .tk-row { display: flex; gap: 14px; align-items: center; position: relative; z-index: 1; padding-top: 4px; }
                .tk-polaroid {
                  width: 82px; padding: 4px 4px 10px 4px; border-radius: 12px; flex-shrink: 0;
                  background: rgba(255, 255, 255, 0.92); transform: rotate(-2.5deg);
                  box-shadow: 0 8px 18px rgba(45, 58, 90, 0.14);
                }
                .dark .tk-polaroid { background: rgba(34, 42, 58, 0.92); }
                .tk-cov { width: 100%; height: 104px; object-fit: cover; border-radius: 8px; display: block; background: var(--border); }
                .tk-cov[src=""] { display: none; }
                .tk-info { min-width: 0; flex: 1; display: flex; flex-direction: column; gap: 5px; }
                .tk-title {
                  font-size: 18px; font-weight: 700; color: var(--ink); line-height: 1.25;
                  display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden;
                }
                .tk-author { font-size: 12px; color: var(--ink-secondary); }
                .tk-tags { display: flex; gap: 5px; flex-wrap: nowrap; overflow: hidden; margin-top: 2px; }
                .bd-tag {
                  font-size: 10px; font-weight: 600; padding: 2px 9px; border-radius: 99px; white-space: nowrap;
                  color: var(--accent); background: color-mix(in srgb, var(--accent) 13%, transparent);
                }
                .tk-stub {
                  position: relative; z-index: 1; display: flex; align-items: center; justify-content: space-between; gap: 10px;
                  padding-top: 10px; border-top: 1.2px dashed color-mix(in srgb, var(--accent) 28%, var(--border));
                  font-size: 11px; color: var(--ink-secondary);
                }
                .tk-stub-l { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
                .tk-stub-r {
                  flex-shrink: 0; font-weight: 600; color: var(--accent);
                  background: color-mix(in srgb, var(--accent) 12%, transparent); padding: 2px 9px; border-radius: 99px;
                }
                .tk-stub-r:empty { display: none; }
                """,
                htmlTemplate: """
                <div class="tk-wrap">
                  <div class="tk-tape"></div>
                  <svg class="tk-cloud" viewBox="0 0 96 68" fill="none">
                    <path d="M24 44 C15 44, 10 38, 12 30 C13 24, 19 20, 26 21 C30 13, 41 10, 50 14 C57 12, 67 16, 69 24 C77 25, 82 31, 80 38 C78 44, 72 46, 65 46 Z" fill="#FFFFFF" fill-opacity="0.82" stroke="#8EB7E5" stroke-width="1.6"/>
                    <path d="M62 10 L64 15 L69 17 L64 19 L62 24 L60 19 L55 17 L60 15 Z" fill="#FFD166"/>
                    <circle cx="78" cy="14" r="2.6" fill="#F4A5B8"/>
                    <path d="M27 33 Q30 36 33 33 M41 33 Q44 36 47 33" stroke="#6E7D96" stroke-width="1.4" stroke-linecap="round"/>
                    <circle cx="25" cy="36" r="2.2" fill="#F7B2C4" opacity="0.7"/>
                    <circle cx="49" cy="36" r="2.2" fill="#F7B2C4" opacity="0.7"/>
                  </svg>
                  <div class="tk-row">
                    <div class="tk-polaroid"><img class="tk-cov" src="{{coverDataURL}}" alt=""></div>
                    <div class="tk-info">
                      <div class="tk-title">{{title}}</div>
                      <div class="tk-author">{{author}} · {{status}}</div>
                      <div class="tk-tags">{{tagsHtml}}</div>
                    </div>
                  </div>
                  <div class="tk-stub">
                    <span class="tk-stub-l">No. {{chapterCount}} · {{latestChapter}}</span>
                    <span class="tk-stub-r">{{sourceName}}</span>
                  </div>
                </div>
                """,
                htmlHeight: 248
            )
        ),

        // 4. 纯原生极速双瓷砖 Bento 版
        BookDetailTemplate(
            id: UUID(uuidString: "A1000001-0001-4001-8001-000000000004")!,
            name: "极速双瓷砖",
            tagline: "纯原生 120Hz · 零 WebView",
            isBuiltIn: true,
            config: BookDetailThemeConfig(
                layoutStyle: .bento,
                autoPreloadTOC: true,
                enableAICharacters: true,
                introLineLimit: 6,
                tocPreviewCount: 0,
                customCSS: """
                .bd-page {
                  --layout: bento;
                  --intro-lines: 6;
                  --toc-preview-count: 0;
                }
                .bd-hero { order: 1; }
                .bd-metrics { order: 2; }
                .bd-toc { order: 3; }
                .bd-comments { order: 4; }
                .bd-intro { order: 5; }
                .bd-tags { order: 6; }
                .bd-characters { order: 7; }
                .bd-sources { order: 8; }
                .bd-card { border-radius: 22px; border: 1px solid rgba(15, 23, 42, 0.08); }
                .dark .bd-card { border: 1px solid rgba(255, 255, 255, 0.12); }
                .bd-rank-badge { background: rgba(180, 83, 9, 0.12); color: #9A3412; }
                .dark .bd-rank-badge { background: rgba(251, 191, 36, 0.18); color: #FDE68A; }
                """,
                htmlTemplate: nil,
                htmlHeight: 220
            )
        )
    ]
}
