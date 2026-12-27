import SwiftData
import SwiftSoup
import SwiftUI
import UIKit
import WebKit

// MARK: - AI Characters & Highlights (On-Demand Only)

struct BookDetailCharacterItem: Identifiable, Codable, Hashable, Sendable {
    var id: String { "\(name)|\(role)" }
    let name: String
    let role: String
    let trait: String
}

struct BookDetailAIAnalysis: Codable, Hashable, Sendable {
    let characters: [BookDetailCharacterItem]
    let highlights: [String]
}

enum BookDetailAICharacterParser {
    /// Parses JSON returned by the AI model (tolerating markdown code fences and trailing prose).
    static func parse(_ rawText: String) -> BookDetailAIAnalysis? {
        let stripped = rawText
            .replacingOccurrences(of: #"```(?:json)?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let jsonSlice: String
        if let first = stripped.firstIndex(of: "{"), let last = stripped.lastIndex(of: "}"), first < last {
            jsonSlice = String(stripped[first...last])
        } else {
            jsonSlice = stripped
        }

        guard let data = jsonSlice.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        var characters: [BookDetailCharacterItem] = []
        if let rawChars = obj["characters"] as? [[String: Any]] {
            for item in rawChars.prefix(6) {
                let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let role = (item["role"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "角色"
                let trait = (item["trait"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !name.isEmpty else { continue }
                characters.append(BookDetailCharacterItem(
                    name: String(name.prefix(12)),
                    role: String(role.prefix(10)),
                    trait: String(trait.prefix(32))
                ))
            }
        }

        var highlights: [String] = []
        if let rawHighlights = obj["highlights"] as? [String] {
            for line in rawHighlights.prefix(4) {
                let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    highlights.append(String(clean.prefix(48)))
                }
            }
        }

        guard !characters.isEmpty || !highlights.isEmpty else { return nil }
        return BookDetailAIAnalysis(characters: characters, highlights: highlights)
    }
}

@MainActor
final class BookDetailAICharacterService {
    static let shared = BookDetailAICharacterService()

    private var cache: [String: BookDetailAIAnalysis] = [:]
    private var order: [String] = []

    func cached(for key: String) -> BookDetailAIAnalysis? {
        cache[key]
    }

    func analyze(
        cacheKey: String,
        title: String,
        author: String,
        intro: String,
        tags: [String],
        chapterTitles: [String]
    ) async throws -> BookDetailAIAnalysis {
        if let hit = cache[cacheKey] { return hit }

        let systemPrompt = """
        你是中文网文编辑助手。请严格只根据用户提供的书名、简介、标签和章节标题，提炼主要角色与核心看点，严禁凭空编造未出现的角色。
        只输出合法 JSON（不要 Markdown 围栏，不要额外解释），格式：
        {"characters":[{"name":"姓名(2-6字)","role":"定位(如男主/女主/配角)","trait":"15字以内人设"}],"highlights":["20字以内核心看点1","看点2"]}
        若简介未出现明确角色名，characters 返回空数组 []，重点给出 2-3 条 highlights。
        """

        let tagLine = tags.prefix(8).joined(separator: "、")
        let chapterSample = chapterTitles.prefix(12).joined(separator: " / ")
        let userPrompt = """
        书名：\(title)
        作者：\(author.isEmpty ? "佚名" : author)
        标签：\(tagLine.isEmpty ? "无" : tagLine)
        简介：\(intro.isEmpty ? "暂无简介" : String(intro.prefix(650)))
        部分章节名：\(chapterSample.isEmpty ? "暂无" : chapterSample)
        """

        let reply = try await AIReadingCompanionStore.shared.askWithPrompt(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            maxTokens: 480
        )

        guard let parsed = BookDetailAICharacterParser.parse(reply) else {
            throw NSError(
                domain: "BookDetailAI",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "AI 返回格式无法解析，请稍后重试"]
            )
        }
        store(parsed, for: cacheKey)
        return parsed
    }

    private func store(_ value: BookDetailAIAnalysis, for key: String) {
        if cache[key] == nil {
            order.append(key)
            if order.count > 40, let oldest = order.first {
                order.removeFirst()
                cache.removeValue(forKey: oldest)
            }
        }
        cache[key] = value
    }
}

// MARK: - Route-B Sandboxed HTML/CSS Card (Zero JS, Offline CSP, Data-URL Cover Bridge)

struct BookDetailSandboxedHTMLCard: View {
    let htmlTemplate: String
    let css: String
    let values: BookDetailTemplateValues
    let coverURL: String?
    let referer: String?
    let height: CGFloat
    let palette: AppSkinPalette
    let isDark: Bool

    @State private var coverDataURL: String = ""

    var body: some View {
        let resolvedValues = BookDetailTemplateValues(
            title: values.title,
            author: values.author,
            wordCount: values.wordCount,
            status: values.status,
            chapterCount: values.chapterCount,
            latestChapter: values.latestChapter,
            sourceName: values.sourceName,
            sourceCount: values.sourceCount,
            rankBadge: values.rankBadge,
            tags: values.tags,
            intro: values.intro,
            coverDataURL: coverDataURL
        )
        let document = BookDetailHTMLTemplateRenderer.buildSandboxedDocument(
            htmlTemplate: htmlTemplate,
            css: css,
            values: resolvedValues,
            isDark: isDark,
            accentHex: Self.hexString(from: palette.accent, fallback: "#A65242"),
            inkHex: Self.hexString(from: palette.inkPrimary, fallback: isDark ? "#ECECEC" : "#1D1D1F"),
            inkSecondaryHex: Self.hexString(from: palette.inkSecondary, fallback: isDark ? "#A8A8AD" : "#5F5F66"),
            cardBgHex: Self.hexString(from: palette.cardSurface, fallback: isDark ? "#1C1C1E" : "#FFFFFF"),
            borderHex: Self.hexString(from: palette.cardBorder, fallback: isDark ? "#2C2C2E" : "#E5E2DA")
        )

        BookDetailOfflineWebView(htmlDocument: document)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .task(id: "\(coverURL ?? "")|\(referer ?? "")") {
                guard let coverURL, !coverURL.isEmpty else {
                    coverDataURL = ""
                    return
                }
                if let img = await CoverImageCache.shared.loadImage(for: coverURL, referer: referer),
                   let jpeg = img.jpegData(compressionQuality: 0.78) {
                    coverDataURL = "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
                } else {
                    coverDataURL = ""
                }
            }
    }

    static func hexString(from color: Color, fallback: String) -> String {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return fallback }
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}

private struct BookDetailOfflineWebView: UIViewRepresentable {
    let htmlDocument: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = false
        config.defaultWebpagePreferences = prefs
        config.websiteDataStore = .nonPersistent()
        if let cached = OfflineHTMLSandbox.cachedRuleList {
            config.userContentController.add(cached)
        }

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.isUserInteractionEnabled = false
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        guard context.coordinator.lastLoadedHTML != htmlDocument else { return }
        context.coordinator.lastLoadedHTML = htmlDocument
        let doc = htmlDocument
        if OfflineHTMLSandbox.cachedRuleList != nil {
            uiView.loadHTMLString(doc, baseURL: nil)
        } else {
            Task { @MainActor in
                if let rules = await OfflineHTMLSandbox.ensureRuleList() {
                    uiView.configuration.userContentController.add(rules)
                }
                uiView.loadHTMLString(doc, baseURL: nil)
            }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastLoadedHTML: String = ""

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            let url = navigationAction.request.url
            if url == nil || url?.scheme?.lowercased() == "about" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }
}

// MARK: - `<useweb>` / `<usehtml>` Book-Info HTML Support

struct BookDetailUseHTMLButton: Identifiable, Equatable {
    let id: Int
    let title: String
    let script: String
}

enum BookDetailUseWebIntroHelper {
    private static let openTagRegex = try? NSRegularExpression(pattern: #"(?i)<\s*useweb\b[^>]*>"#)
    private static let closeTagRegex = try? NSRegularExpression(pattern: #"(?i)</\s*useweb\s*>"#)
    private static let openHTMLTagRegex = try? NSRegularExpression(pattern: #"(?i)<\s*usehtml\b[^>]*>"#)
    private static let closeHTMLTagRegex = try? NSRegularExpression(pattern: #"(?i)</\s*usehtml\s*>"#)
    private static let buttonTagRegex = try? NSRegularExpression(pattern: #"(?is)<\s*button\b[^>]*>(.*?)</\s*button\s*>"#)
    private static let brTagRegex = try? NSRegularExpression(pattern: #"(?i)<\s*br\s*/?\s*>"#)
    private static let stripTagsRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#)

    static func isUseWeb(_ raw: String) -> Bool {
        raw.range(of: "<useweb", options: [.caseInsensitive]) != nil
    }

    static func isUseHTML(_ raw: String) -> Bool {
        raw.range(of: "<usehtml", options: [.caseInsensitive]) != nil
    }

    static func parseUseHTML(_ raw: String) -> (bodyText: String, buttons: [BookDetailUseHTMLButton]) {
        var html = raw
        if let open = openHTMLTagRegex {
            html = open.stringByReplacingMatches(in: html, range: NSRange(html.startIndex..., in: html), withTemplate: "")
        }
        if let close = closeHTMLTagRegex {
            html = close.stringByReplacingMatches(in: html, range: NSRange(html.startIndex..., in: html), withTemplate: "")
        }

        var buttons: [BookDetailUseHTMLButton] = []
        if let regex = buttonTagRegex {
            let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
            for (idx, match) in matches.enumerated() {
                guard match.numberOfRanges >= 2, let innerRange = Range(match.range(at: 1), in: html) else { continue }
                let inner = String(html[innerRange])
                if let sep = inner.range(of: "@onclick:", options: [.caseInsensitive]) {
                    let label = unescapeHTML(String(inner[..<sep.lowerBound])).trimmingCharacters(in: .whitespacesAndNewlines)
                    let script = unescapeHTML(String(inner[sep.upperBound...])).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !label.isEmpty && !script.isEmpty {
                        buttons.append(BookDetailUseHTMLButton(id: idx, title: label, script: script))
                    }
                }
            }
            html = regex.stringByReplacingMatches(in: html, range: NSRange(html.startIndex..., in: html), withTemplate: "")
        }

        if let br = brTagRegex {
            html = br.stringByReplacingMatches(in: html, range: NSRange(html.startIndex..., in: html), withTemplate: "\n")
        }
        if let tags = stripTagsRegex {
            html = tags.stringByReplacingMatches(in: html, range: NSRange(html.startIndex..., in: html), withTemplate: "")
        }
        var text = unescapeHTML(html)
        // Drop standalone trailing "收藏" header label left behind after button extraction
        if !buttons.isEmpty {
            text = text.replacingOccurrences(of: #"(?:\n|\s)*收藏\s*$"#, with: "", options: .regularExpression)
        }
        text = text
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, buttons)
    }

    private static func unescapeHTML(_ s: String) -> String {
        s
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    static func unwrapInnerHTML(_ raw: String) -> String {
        var html = raw
        if let open = openTagRegex {
            html = open.stringByReplacingMatches(in: html, range: NSRange(html.startIndex..., in: html), withTemplate: "")
        }
        if let close = closeTagRegex {
            html = close.stringByReplacingMatches(in: html, range: NSRange(html.startIndex..., in: html), withTemplate: "")
        }
        return OfflineHTMLSandbox.sanitizeStaticFragment(html).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func plainText(from raw: String) -> String {
        if isUseHTML(raw) {
            return parseUseHTML(raw).bodyText
        }
        guard isUseWeb(raw) else { return raw }
        let inner = unwrapInnerHTML(raw)
        guard !inner.isEmpty else { return "" }
        if let body = try? SwiftSoup.parseBodyFragment(inner).body(),
           let text = try? LegadoRuleEngine.extractStructuredPlainText(from: body, removingSelectors: "script, style"),
           !text.isEmpty {
            return text
        }
        return inner
            .replacingOccurrences(of: #"(?is)<style\b[^>]*>[\s\S]*?</style>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor
    static func buildSandboxedDocument(
        raw: String,
        palette: AppSkinPalette,
        isDark: Bool
    ) -> String {
        let inner = unwrapInnerHTML(raw)
        let inkHex = hexString(from: palette.inkPrimary, fallback: isDark ? "#ECECEC" : "#1D1D1F")
        let accentHex = hexString(from: palette.accent, fallback: "#A65242")
        return """
        <!doctype html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:;">
        <style>
        html, body {
            margin: 0;
            padding: 0;
            background: transparent !important;
            color: \(inkHex);
            -webkit-text-size-adjust: 100%;
            overflow-x: hidden;
        }
        .card { padding: 2px 0 !important; }
        .section + .section { margin-top: 10px; }
        .section h3::before { background: \(accentHex) !important; }
        </style>
        </head>
        <body>\(inner)</body>
        </html>
        """
    }

    @MainActor
    private static func hexString(from color: Color, fallback: String) -> String {
        BookDetailSandboxedHTMLCard.hexString(from: color, fallback: fallback)
    }
}

struct BookDetailUseWebIntroView: View {
    let rawIntro: String
    let palette: AppSkinPalette
    let isDark: Bool

    @State private var contentHeight: CGFloat = 240

    var body: some View {
        let document = BookDetailUseWebIntroHelper.buildSandboxedDocument(
            raw: rawIntro,
            palette: palette,
            isDark: isDark
        )
        AutoSizingOfflineIntroWebView(htmlDocument: document, measuredHeight: $contentHeight)
            .frame(maxWidth: .infinity)
            .frame(height: max(120, min(contentHeight, 960)))
    }
}

struct BookDetailUseHTMLButtonsBar: View {
    let buttons: [BookDetailUseHTMLButton]
    let palette: AppSkinPalette
    let isRunning: Bool
    let onTap: (BookDetailUseHTMLButton) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(buttons) { item in
                    let isDestructive = item.title.contains("取消") || item.title.contains("移除")
                    let isActive = item.title.contains("★") || item.title.contains("已在")
                    Button {
                        onTap(item)
                    } label: {
                        Text(item.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(
                                isActive ? palette.primaryButtonFg :
                                    (isDestructive ? palette.inkSecondary : palette.accent)
                            )
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(
                                isActive ? palette.accent : palette.cardElevated,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        isActive ? Color.clear : palette.cardBorder.opacity(0.65),
                                        lineWidth: 0.7
                                    )
                            )
                            .contentShape(Rectangle())
                    }
                    .frame(minHeight: 44)
                    .buttonStyle(.plain)
                    .disabled(isRunning)
                }
            }
        }
    }
}

private struct AutoSizingOfflineIntroWebView: UIViewRepresentable {
    let htmlDocument: String
    @Binding var measuredHeight: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(measuredHeight: $measuredHeight) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = false
        config.defaultWebpagePreferences = prefs
        config.websiteDataStore = .nonPersistent()
        if let cached = OfflineHTMLSandbox.cachedRuleList {
            config.userContentController.add(cached)
        }

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.isUserInteractionEnabled = false
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        guard context.coordinator.lastLoadedHTML != htmlDocument else { return }
        context.coordinator.lastLoadedHTML = htmlDocument
        let doc = htmlDocument
        if OfflineHTMLSandbox.cachedRuleList != nil {
            uiView.loadHTMLString(doc, baseURL: nil)
        } else {
            Task { @MainActor in
                if let rules = await OfflineHTMLSandbox.ensureRuleList() {
                    uiView.configuration.userContentController.add(rules)
                }
                uiView.loadHTMLString(doc, baseURL: nil)
            }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastLoadedHTML: String = ""
        @Binding var measuredHeight: CGFloat

        init(measuredHeight: Binding<CGFloat>) {
            self._measuredHeight = measuredHeight
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            let url = navigationAction.request.url
            if url == nil || url?.scheme?.lowercased() == "about" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript(
                "Math.ceil(Math.max(document.body ? document.body.scrollHeight : 0, document.documentElement ? document.documentElement.scrollHeight : 0))",
                in: nil,
                in: .defaultClient
            ) { [weak self] result in
                guard case .success(let value) = result,
                      let num = value as? NSNumber else { return }
                let h = CGFloat(num.doubleValue)
                if h >= 60 {
                    DispatchQueue.main.async {
                        self?.measuredHeight = h + 6
                    }
                }
            }
        }
    }
}

// MARK: - Full Searchable TOC Sheet (All Chapters, No 80-Chapter Cap)

struct BookDetailFullTOCSheet: View {
    let bookTitle: String
    let chapters: [ChapterMeta]
    let currentChapterIndex: Int?
    let palette: AppSkinPalette
    let onSelectChapter: (Int) -> Void
    let onReload: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var isReversed = false

    private var entries: [(position: Int, chapter: ChapterMeta)] {
        let indexed = chapters.enumerated().map { (position: $0.offset, chapter: $0.element) }
        let ordered = isReversed ? Array(indexed.reversed()) : indexed
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ordered }
        return ordered.filter { $0.chapter.title.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkMuted)
                        TextField("搜索章节标题…", text: $query)
                            .font(.subheadline)
                            .foregroundStyle(palette.inkPrimary)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 40)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.7))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                    List {
                        ForEach(entries, id: \.position) { entry in
                            let isCurrent = currentChapterIndex == entry.position
                            Button {
                                dismiss()
                                onSelectChapter(entry.position)
                            } label: {
                                HStack(spacing: 10) {
                                    Text(String(format: "%03d", entry.position + 1))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(isCurrent ? palette.accent : palette.inkMuted)
                                        .frame(minWidth: 30, alignment: .leading)
                                    Text(entry.chapter.title)
                                        .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                                        .foregroundStyle(isCurrent ? palette.accent : palette.inkPrimary)
                                        .lineLimit(1)
                                    Spacer(minLength: 6)
                                    if isCurrent {
                                        Text("当前")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(palette.accent)
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkMuted.opacity(0.6))
                                }
                                .frame(minHeight: 36)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("目录（共 \(chapters.count) 章）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { isReversed.toggle() }
                    } label: {
                        Label(isReversed ? "倒序" : "正序", systemImage: "arrow.up.arrow.down")
                            .font(.subheadline)
                            .foregroundStyle(isReversed ? palette.accent : palette.inkPrimary)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        onReload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(palette.accent)
                    }
                    Button("完成") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
    }
}

// MARK: - Visual + CSS / HTML Book Detail Customizer (Saved into Active ThemePack)

struct BookDetailCustomizeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager

    let palette: AppSkinPalette
    var embeddedInNavigationStack: Bool = true

    @State private var draft: BookDetailThemeConfig
    @State private var cssText: String
    @State private var htmlText: String
    @State private var saveNotice: String?

    init(initialConfig: BookDetailThemeConfig, palette: AppSkinPalette, embeddedInNavigationStack: Bool = true) {
        self.palette = palette
        self.embeddedInNavigationStack = embeddedInNavigationStack
        self._draft = State(initialValue: initialConfig)
        self._cssText = State(initialValue: initialConfig.customCSS ?? "")
        self._htmlText = State(initialValue: initialConfig.htmlTemplate ?? "")
    }

    var body: some View {
        let editorBody = ZStack {
            StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    BookDetailTemplateLibraryCard(
                        palette: palette,
                        activeConfig: currentDraftConfig(),
                        onApplyTemplate: { template in
                            applyTemplateImmediately(template)
                        },
                        onResetToNativeDefault: {
                            applyConfigImmediately(.default, noticeName: "原生默认")
                        },
                        onBuildCurrentConfig: { currentDraftConfig() }
                    )
                    layoutPickerCard
                    dataAndModuleTogglesCard
                    cssEditorCard
                    htmlTemplateCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .navigationTitle("自定义书籍详情页")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if embeddedInNavigationStack {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("保存") { saveToActiveTheme() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }
        }

        if embeddedInNavigationStack {
            NavigationStack { editorBody }
        } else {
            editorBody
        }
    }

    private var layoutPickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("基础骨架预设")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Text("跟随当前主题包")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            HStack(spacing: 10) {
                ForEach(BookDetailLayoutStyle.allCases) { style in
                    let selected = draft.layoutStyle == style
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { draft.layoutStyle = style }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: style.systemIcon)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(selected ? palette.accent : palette.inkSecondary)
                                Text(style.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(selected ? palette.accent : palette.inkPrimary)
                            }
                            Text(style.shortDescription)
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(2)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
                        .background(
                            selected ? palette.accent.opacity(0.14) : palette.cardElevated,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(selected ? palette.accent : palette.cardBorder, lineWidth: selected ? 1.4 : 0.7)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if themeManager.activePack.isBuiltIn {
                Text("当前使用内置主题「\(themeManager.activePack.name)」，点击保存将自动克隆为可编辑自定义主题并立即启用。")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
            if let saveNotice {
                Text(saveNotice)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private var dataAndModuleTogglesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("拿取与显示内容")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)

            Group {
                Toggle("字数指标（书源提供时显示）", isOn: $draft.showWordCount)
                Toggle("总章数指标", isOn: $draft.showChapterCount)
                Toggle("多源切换指标（点击可换源）", isOn: $draft.showSourceCount)
                Toggle("连载状态 / 媒体类型", isOn: $draft.showStatus)
                Divider().opacity(0.35)
                Toggle("横滑榜单与分类标签", isOn: $draft.showTags)
                Toggle("作品简介卡片", isOn: $draft.showIntro)
                Toggle("目录模块", isOn: $draft.showTOC)
                Toggle("书评与源站扩展（书源支持时显示）", isOn: $draft.showComments)
                Toggle("多书源快捷切换条", isOn: $draft.showSources)
                Divider().opacity(0.35)
                Toggle("AI 人物与看点（手动点击触发）", isOn: $draft.enableAICharacters)
                Toggle("进入详情页自动后台预拉目录", isOn: $draft.autoPreloadTOC)
            }
            .font(.subheadline)
            .foregroundStyle(palette.inkPrimary)
            .tint(palette.accent)

            Divider().opacity(0.35)

            Stepper("简介默认折叠行数：\(draft.introLineLimit) 行", value: $draft.introLineLimit, in: 2...12)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
            Stepper("目录快捷预览条数：\(draft.tocPreviewCount) 条", value: $draft.tocPreviewCount, in: 0...8)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private var cssEditorCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("自定义 CSS（显隐 / 排序 / 样式）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Button("填入示例") { cssText = BookDetailThemeConfig.starterCSSExample }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                if !cssText.isEmpty {
                    Button("清空") { cssText = "" }
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            Text("支持 `.bd-page`（`--layout` / `--intro-lines` / `--toc-preview-count`）、`.bd-hero/.bd-metrics/.bd-tags/.bd-toc/.bd-comments/.bd-intro/.bd-characters/.bd-sources/.bd-custom-card`（`order` / `display: none`）、`.bd-metric-*`、`.bd-card`、`.bd-rank-badge` 与 `.dark`。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)

            TextEditor(text: $cssText)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(palette.inkPrimary)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 120)
                .padding(8)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.7))
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private var htmlTemplateCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("路线 B · 沙盒 HTML 卡片（可选）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Button("海报示例") {
                    htmlText = BookDetailThemeConfig.starterHTMLPosterTemplate
                    if cssText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        cssText = BookDetailThemeConfig.starterHTMLPosterCSS
                    } else if !cssText.contains(".poster") {
                        cssText += "\n" + BookDetailThemeConfig.starterHTMLPosterCSS
                    }
                    draft.htmlHeight = 148
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.accent)
                if !htmlText.isEmpty {
                    Button("清空") { htmlText = "" }
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
            }

            Text("留空时保持 100% 纯原生零开销；填写后将在禁用 JS 的离线沙盒中渲染自定义卡片，并与上面 CSS 共用样式。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(BookDetailHTMLTemplateRenderer.availableTokens, id: \.token) { item in
                        Button {
                            htmlText += item.token
                        } label: {
                            Text("\(item.label) \(item.token)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            TextEditor(text: $htmlText)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(palette.inkPrimary)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 110)
                .padding(8)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.7))

            if !htmlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("HTML 卡片高度")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                        Spacer()
                        Text("\(Int(draft.htmlHeight)) pt")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.inkSecondary)
                    }
                    Slider(value: $draft.htmlHeight, in: 96...420, step: 8)
                        .tint(palette.accent)
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private func currentDraftConfig() -> BookDetailThemeConfig {
        var finalConfig = draft
        let cleanCSS = cssText.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHTML = htmlText.trimmingCharacters(in: .whitespacesAndNewlines)
        finalConfig.customCSS = cleanCSS.isEmpty ? nil : cleanCSS
        finalConfig.htmlTemplate = cleanHTML.isEmpty ? nil : cleanHTML
        return finalConfig
    }

    private func applyTemplateImmediately(_ template: BookDetailTemplate) {
        applyConfigImmediately(template.config, noticeName: template.name)
    }

    private func applyConfigImmediately(_ config: BookDetailThemeConfig, noticeName: String) {
        draft = config
        cssText = config.customCSS ?? ""
        htmlText = config.htmlTemplate ?? ""
        if persistConfigToActiveTheme(config) {
            saveNotice = "已选用「\(noticeName)」并写入当前主题"
        }
    }

    @discardableResult
    private func persistConfigToActiveTheme(_ finalConfig: BookDetailThemeConfig) -> Bool {
        var targetPack = themeManager.activePack
        if targetPack.isBuiltIn {
            do {
                targetPack = try themeManager.duplicatePack(
                    targetPack,
                    name: "\(targetPack.name)·详情定制",
                    activateGlobal: true
                )
            } catch {
                saveNotice = "创建主题副本失败：\(error.localizedDescription)"
                return false
            }
        }
        targetPack.bookDetail = finalConfig
        if themeManager.updatePack(targetPack, pruneOrphans: false) {
            return true
        } else {
            saveNotice = "保存主题配置失败"
            return false
        }
    }

    private func saveToActiveTheme() {
        if persistConfigToActiveTheme(currentDraftConfig()) {
            dismiss()
        }
    }
}

// MARK: - Book Detail Template Library Card (Built-in 4 + User Saved + Paste/Export JSON)

private struct BookDetailTemplateLibraryCard: View {
    let palette: AppSkinPalette
    let activeConfig: BookDetailThemeConfig
    let onApplyTemplate: (BookDetailTemplate) -> Void
    let onResetToNativeDefault: () -> Void
    let onBuildCurrentConfig: () -> BookDetailThemeConfig

    @State private var showSaveAlert = false
    @State private var newTemplateName = ""
    @State private var renameTarget: BookDetailTemplate?
    @State private var renameText = ""
    @State private var showPasteImport = false
    @State private var pasteText = ""
    @State private var statusBanner: String?

    private var store: BookDetailTemplateStore { BookDetailTemplateStore.shared }

    var body: some View {
        let templates = store.allTemplates
        let matchedID = store.matchingTemplateID(for: activeConfig)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("详情页模板库")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Button {
                    pasteText = ""
                    showPasteImport = true
                } label: {
                    Label("粘贴 JSON", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)

                Button {
                    newTemplateName = ""
                    showSaveAlert = true
                } label: {
                    Label("另存当前", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)
            }

            Text("点选即写入当前主题；长按卡片可复制、重命名、复制 JSON 或删除。也支持直接从文件/微信分享 `.guanyedetail.json` 导入。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(templates) { item in
                        let isSelected = matchedID == item.id
                        Button {
                            onApplyTemplate(item)
                            statusBanner = nil
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 5) {
                                    Text(item.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(palette.accent)
                                    }
                                }

                                Text(item.tagline)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)

                                HStack(spacing: 5) {
                                    Text(item.isBuiltIn ? "内置" : "我的")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(item.isBuiltIn ? palette.inkSecondary : palette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            (item.isBuiltIn ? palette.inkMuted : palette.accent).opacity(0.14),
                                            in: Capsule()
                                        )
                                    Text(item.badgeLabel)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(palette.inkSecondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(palette.inkPrimary.opacity(0.06), in: Capsule())
                                }
                            }
                            .padding(11)
                            .frame(width: 158, alignment: .leading)
                            .background(
                                isSelected ? palette.accent.opacity(0.13) : palette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 1.4 : 0.7)
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                onApplyTemplate(item)
                            } label: {
                                Label("应用到当前主题", systemImage: "checkmark.circle")
                            }
                            Button {
                                let dup = store.duplicateTemplate(item)
                                onApplyTemplate(dup)
                                statusBanner = "已复制为「\(dup.name)」"
                            } label: {
                                Label("复制为新模板", systemImage: "doc.on.doc")
                            }
                            Button {
                                if let data = try? store.exportJSONData(for: item),
                                   let json = String(data: data, encoding: .utf8) {
                                    UIPasteboard.general.string = json
                                    statusBanner = "已复制「\(item.name)」的模板 JSON"
                                }
                            } label: {
                                Label("复制模板 JSON", systemImage: "square.and.arrow.up")
                            }
                            if !item.isBuiltIn {
                                Button {
                                    renameText = item.name
                                    renameTarget = item
                                } label: {
                                    Label("重命名", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    store.deleteTemplate(id: item.id)
                                    statusBanner = "已删除「\(item.name)」"
                                } label: {
                                    Label("删除模板", systemImage: "trash")
                                }
                            }
                        }
                    }

                    Button {
                        onResetToNativeDefault()
                        statusBanner = nil
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.uturn.backward.circle")
                                    .font(.caption.weight(.semibold))
                                Text("原生默认")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(palette.inkSecondary)
                            Text("清空自定义 CSS/HTML")
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                                .lineLimit(1)
                            Text("恢复出厂")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(palette.inkMuted)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.inkPrimary.opacity(0.06), in: Capsule())
                        }
                        .padding(11)
                        .frame(width: 132, alignment: .leading)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(palette.cardBorder, style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
                        )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }

            if let statusBanner {
                Text(statusBanner)
                    .font(.caption)
                    .foregroundStyle(palette.accent)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
        .alert("另存为详情页模板", isPresented: $showSaveAlert) {
            TextField("输入模板名称（如：古风书签）", text: $newTemplateName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let saved = store.saveNewTemplate(name: newTemplateName, config: onBuildCurrentConfig())
                statusBanner = "已保存「\(saved.name)」到模板库"
            }
        } message: {
            Text("将当前骨架、开关、CSS 与 HTML 打包保存，后续可一键切换复用。")
        }
        .alert("重命名模板", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("新的模板名称", text: $renameText)
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("确定") {
                if let target = renameTarget {
                    store.renameTemplate(id: target.id, newName: renameText)
                    statusBanner = "已重命名为「\(renameText.trimmingCharacters(in: .whitespacesAndNewlines))」"
                }
                renameTarget = nil
            }
        }
        .sheet(isPresented: $showPasteImport) {
            NavigationStack {
                ZStack {
                    StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("支持直接粘贴单个或多个书籍详情页模板 JSON（自动剥离 Markdown 代码块），导入后自动选中第一套并写入当前主题。")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)

                        HStack {
                            Button {
                                if let clip = UIPasteboard.general.string {
                                    pasteText = clip
                                }
                            } label: {
                                Label("从剪贴板粘贴", systemImage: "doc.on.clipboard.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            if !pasteText.isEmpty {
                                Button("清空") { pasteText = "" }
                                    .font(.caption)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }

                        TextEditor(text: $pasteText)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(palette.inkPrimary)
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.7))

                        if let statusBanner {
                            Text(statusBanner)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    .padding(16)
                }
                .navigationTitle("粘贴导入详情页模板")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("取消") { showPasteImport = false }
                            .foregroundStyle(palette.inkSecondary)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("导入并启用") {
                            do {
                                let imported = try store.importTemplates(from: pasteText)
                                if let first = imported.first {
                                    onApplyTemplate(first)
                                }
                                statusBanner = imported.count == 1
                                    ? "已导入并启用「\(imported[0].name)」"
                                    : "已批量导入 \(imported.count) 套模板并启用「\(imported[0].name)」"
                                showPasteImport = false
                            } catch {
                                statusBanner = error.localizedDescription
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .disabled(pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

// MARK: - Book Detail Streaming Source Switcher Sheet (Tap Source Pill to Switch Sources)

struct BookDetailSourcePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled })
    private var enabledSources: [BookSourceRecord]

    let currentResult: SearchBookResult
    let initialCandidates: [SearchBookResult]
    let expectedCategory: BookMediaCategory
    let palette: AppSkinPalette
    let onSelectSource: (SearchBookResult, [SearchBookResult]) -> Void

    @State private var ranked: [SourceSwitchRanker.RankedEntry] = []
    @State private var isSearching = false
    @State private var completedCount = 0
    @State private var totalCount = 0
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            ZStack {
                StudyCanvasBackgroundView(palette: palette).ignoresSafeArea()
                VStack(spacing: 0) {
                    if isSearching {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在并发搜索备选书源（\(completedCount)/\(max(totalCount, 1))）…")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    }

                    List {
                        ForEach(ranked, id: \.item.id) { entry in
                            let candidate = entry.item
                            let isCurrent = candidate.sourceIdentifier == currentResult.sourceIdentifier
                                && candidate.bookURL == currentResult.bookURL
                            Button {
                                let allItems = ranked.map(\.item)
                                dismiss()
                                onSelectSource(candidate, allItems)
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(candidate.sourceName)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(isCurrent ? palette.accent : palette.inkPrimary)
                                            if isCurrent {
                                                Text("当前源")
                                                    .font(.system(size: 10, weight: .semibold))
                                                    .foregroundStyle(palette.accent)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(palette.accent.opacity(0.14), in: Capsule())
                                            }
                                            if entry.latencyMs > 0 {
                                                Text("\(entry.latencyMs)ms")
                                                    .font(.system(size: 10, design: .monospaced))
                                                    .foregroundStyle(palette.inkMuted)
                                            }
                                        }
                                        if let latest = candidate.latestChapter, !latest.isEmpty {
                                            Text("最新：\(latest)")
                                                .font(.caption)
                                                .foregroundStyle(palette.inkSecondary)
                                                .lineLimit(1)
                                        } else {
                                            Text(candidate.author.isEmpty ? "佚名" : candidate.author)
                                                .font(.caption)
                                                .foregroundStyle(palette.inkMuted)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 6)
                                    Image(systemName: isCurrent ? "checkmark.circle.fill" : "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(isCurrent ? palette.accent : palette.inkMuted)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.clear)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("切换书源（\(ranked.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        startSourceSearch()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(palette.accent)
                    }
                    .disabled(isSearching)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.accent)
                }
            }
        }
        .onAppear {
            if ranked.isEmpty {
                let seed = initialCandidates.map { (item: $0, latencyMs: 0) }
                ranked = SourceSwitchRanker.rank(
                    candidates: seed,
                    targetTitle: currentResult.title,
                    targetAuthor: currentResult.author,
                    currentSourceURL: currentResult.sourceIdentifier,
                    currentBookURL: currentResult.bookURL,
                    prioritizeAlternatives: false
                )
            }
            startSourceSearch()
        }
        .onDisappear {
            searchTask?.cancel()
            searchTask = nil
        }
    }

    private func startSourceSearch() {
        searchTask?.cancel()
        let title = currentResult.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }

        let parsedSources = enabledSources.compactMap(\.parsedSource)
            .filter { ($0.searchUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) }
        let includeCustomAPI = apiConfig.isEnabled
            && !apiConfig.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let apiSnapshot = apiConfig.snapshot
        let category = expectedCategory

        isSearching = true
        completedCount = 0
        totalCount = parsedSources.count + (includeCustomAPI ? 1 : 0)

        searchTask = Task {
            var collected: [(item: SearchBookResult, latencyMs: Int)] = initialCandidates.map { ($0, 0) }
            var seenKeys: Set<String> = Set(initialCandidates.map { "\($0.sourceIdentifier)|\($0.bookURL)" })

            await withTaskGroup(of: [(item: SearchBookResult, latencyMs: Int)].self) { group in
                let maxConcurrent = 6
                var nextIdx = 0

                func addNext() {
                    guard nextIdx < parsedSources.count else { return }
                    let src = parsedSources[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        let start = ContinuousClock.now
                        let items = (try? await LegadoProvider(source: src).search(keyword: title, page: 1)) ?? []
                        let elapsed = start.duration(to: .now)
                        let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
                        let filtered = items.filter { candidate in
                            SourceSwitchPolicy.targetType(
                                expectedCategory: category,
                                candidate: candidate,
                                sourceInAudioMode: LegadoProvider.isSourceInAudioMode(sourceURL: candidate.sourceIdentifier),
                                sourceInMangaMode: LegadoProvider.isSourceInMangaMode(sourceURL: candidate.sourceIdentifier),
                                sourceInVideoMode: LegadoProvider.isSourceInVideoMode(sourceURL: candidate.sourceIdentifier)
                            ) != nil && (candidate.title == title || candidate.title.localizedCaseInsensitiveContains(title) || title.localizedCaseInsensitiveContains(candidate.title))
                        }
                        return filtered.prefix(2).map { ($0, max(1, ms)) }
                    }
                }

                if includeCustomAPI && category == .novel {
                    group.addTask {
                        let start = ContinuousClock.now
                        let items = (try? await CustomAPIProvider(config: apiSnapshot).search(keyword: title)) ?? []
                        let elapsed = start.duration(to: .now)
                        let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
                        return items.filter { $0.title.localizedCaseInsensitiveContains(title) }.prefix(2).map { ($0, max(1, ms)) }
                    }
                }

                for _ in 0..<min(maxConcurrent, parsedSources.count) { addNext() }

                for await batch in group {
                    if Task.isCancelled { break }
                    completedCount += 1
                    var changed = false
                    for pair in batch {
                        let k = "\(pair.item.sourceIdentifier)|\(pair.item.bookURL)"
                        if seenKeys.insert(k).inserted {
                            collected.append(pair)
                            changed = true
                        }
                    }
                    if changed {
                        ranked = SourceSwitchRanker.rank(
                            candidates: collected,
                            targetTitle: currentResult.title,
                            targetAuthor: currentResult.author,
                            currentSourceURL: currentResult.sourceIdentifier,
                            currentBookURL: currentResult.bookURL,
                            prioritizeAlternatives: false
                        )
                    }
                    addNext()
                }
            }
            if !Task.isCancelled {
                isSearching = false
            }
        }
    }
}
