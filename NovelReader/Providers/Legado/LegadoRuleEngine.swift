import Foundation
import SwiftSoup

/// Core rule evaluator implementing the mainstream Legado (阅读 3.0) rule syntax:
/// - `<prefix><js>...</js><suffix>` and `<prefix>@js:...` pipelines
/// - CSS selectors & Legado shorthand (`class.foo.0@tag.a@href`, `!0` negative filter)
/// - XPath (`//div[@class='x']/a/@href`, `@XPath:...`) translated to SwiftSoup queries
/// - JSONPath (`$.data.list[*].name`, `$..title`, `@json:...`)
/// - Regex replacement (`##pattern##replacement`)
/// - Combinators (`||` fallback, `&&` concat)
/// - Templates (`{{...}}`)
/// - Full sandboxed JavaScriptCore runtime (`jsLib`, `java`, `source`, `cookie`, `cache`, `book`)
struct LegadoRuleEngine: Sendable {
    let config: LegadoJSContextConfig

    var baseUrl: String { config.baseUrl }
    var keyword: String { config.keyword }

    init(config: LegadoJSContextConfig) {
        self.config = config
    }

    init(baseUrl: String, keyword: String = "", source: LegadoBookSource? = nil) {
        self.config = LegadoJSContextConfig(source: source, baseUrl: baseUrl, keyword: keyword)
    }

    // MARK: - Synchronous API (kept for lightweight rules & unit tests)

    func evaluateString(rule rawRule: String?, in content: String, isURL: Bool = false, parseJSResultAsJSON: Bool = false) throws -> String {
        guard let rawRule = rawRule?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRule.isEmpty else {
            return ""
        }

        if let split = extractJSSection(from: rawRule) {
            var intermediate = content
            if !split.prefix.isEmpty {
                intermediate = try evaluateRuleChainString(split.prefix, in: content)
            }
            let effectiveScript = try expandJSONPathPlaceholdersInScript(split.script, content: content)
            let jsOutput = try LegadoJSSandbox.evaluateSync(
                script: effectiveScript,
                result: intermediate,
                config: config,
                parseResultAsJSON: parseJSResultAsJSON && split.prefix.isEmpty
            )
            let finalOutput: String
            if !split.suffix.isEmpty {
                finalOutput = try evaluateString(rule: split.suffix, in: jsOutput, isURL: false)
            } else {
                finalOutput = jsOutput
            }
            let trimmed = finalOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            return isURL ? resolveURL(trimmed) : trimmed
        }

        if rawRule.contains("{{") && rawRule.contains("}}") {
            let expanded = try expandTemplates(in: rawRule, content: content, preserveNetworkPlaceholders: false)
            let trimmed = expanded.trimmingCharacters(in: .whitespacesAndNewlines)
            return isURL ? resolveURL(trimmed) : trimmed
        }

        let output = try evaluateRuleChainString(rawRule, in: content).trimmingCharacters(in: .whitespacesAndNewlines)
        return isURL ? resolveURL(output) : output
    }

    func evaluateList(rule rawRule: String?, in content: String) throws -> [String] {
        guard let rawRule = rawRule?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRule.isEmpty else {
            return []
        }

        // Handle `<prefix><js>...</js><suffix>` list rules (e.g. `<js> ... data; </js>$.data`)
        if let split = extractJSSection(from: rawRule) {
            var intermediate = content
            if !split.prefix.isEmpty {
                intermediate = try evaluateRuleChainString(split.prefix, in: content)
            }
            let jsOutput = try LegadoJSSandbox.evaluateSync(
                script: expandJSONPathPlaceholdersInScript(split.script, content: content),
                result: intermediate,
                config: config,
                parseResultAsJSON: false
            )
            if !split.suffix.isEmpty {
                return try evaluateList(rule: split.suffix, in: jsOutput)
            }
            return try decodeJSListOutput(jsOutput)
        }

        return try evaluateStaticList(rule: rawRule, in: content)
    }

    // MARK: - Async API (runs JS off MainActor so `java.ajax` & `startBrowserAwait` never block UI)

    func evaluateStringAsync(rule rawRule: String?, in content: String, isURL: Bool = false, parseJSResultAsJSON: Bool = false) async throws -> String {
        guard let rawRule = rawRule?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRule.isEmpty else {
            return ""
        }

        if let split = extractJSSection(from: rawRule) {
            var intermediate = content
            if !split.prefix.isEmpty {
                intermediate = try evaluateRuleChainString(split.prefix, in: content)
            }
            let effectiveScript = try expandJSONPathPlaceholdersInScript(split.script, content: content)
            let jsOutput = try await LegadoJSSandbox.evaluateAsync(
                script: effectiveScript,
                result: intermediate,
                config: config,
                parseResultAsJSON: parseJSResultAsJSON && split.prefix.isEmpty
            )
            let finalOutput: String
            if !split.suffix.isEmpty {
                finalOutput = try await evaluateStringAsync(rule: split.suffix, in: jsOutput, isURL: false)
            } else {
                finalOutput = jsOutput
            }
            let trimmed = finalOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            return isURL ? resolveURL(trimmed) : trimmed
        }

        return try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
            try evaluateString(rule: rawRule, in: content, isURL: isURL, parseJSResultAsJSON: parseJSResultAsJSON)
        }
    }

    /// Expands `{{...}}` JS/JSONPath templates inside URL specs (`searchUrl`, `exploreUrl`)
    /// while preserving `{{key}}` and `{{page}}` for charset-aware URL encoding in `LegadoNetwork`.
    func expandURLTemplatesAsync(in rawURL: String) async throws -> String {
        let engine = self
        return try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
            try engine.expandTemplates(in: rawURL, content: "", preserveNetworkPlaceholders: true)
        }
    }

    func evaluateListAsync(rule rawRule: String?, in content: String) async throws -> [String] {
        guard let rawRule = rawRule?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRule.isEmpty else {
            return []
        }

        if let split = extractJSSection(from: rawRule) {
            var intermediate = content
            if !split.prefix.isEmpty {
                intermediate = try evaluateRuleChainString(split.prefix, in: content)
            }
            let jsOutput = try await LegadoJSSandbox.evaluateAsync(
                script: expandJSONPathPlaceholdersInScript(split.script, content: content),
                result: intermediate,
                config: config,
                parseResultAsJSON: false
            )
            if !split.suffix.isEmpty {
                return try await evaluateListAsync(rule: split.suffix, in: jsOutput)
            }
            return try decodeJSListOutput(jsOutput)
        }

        return try evaluateStaticList(rule: rawRule, in: content)
    }

    /// High-throughput background chapter extraction avoiding per-chapter JSON re-serialization/re-parsing
    /// and MainActor hops (parses 3,000+ chapters in milliseconds instead of seconds).
    func extractChapterMetasAsync(
        listRule rawListRule: String?,
        nameRule rawNameRule: String?,
        urlRule rawURLRule: String?,
        in content: String,
        fallbackURL: String
    ) async throws -> [ChapterMeta] {
        guard let listRule = rawListRule?.trimmingCharacters(in: .whitespacesAndNewlines), !listRule.isEmpty else {
            return []
        }

        let cleanNameRule = rawNameRule?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanURLRule = rawURLRule?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let canUseFastJSONField = isSimpleStaticJSONFieldRule(cleanNameRule)
            && (cleanURLRule.isEmpty || isSimpleStaticJSONFieldRule(cleanURLRule))

        // Step 1: Evaluate chapter list (JS or static) off MainActor
        if let split = extractJSSection(from: listRule) {
            var intermediate = content
            if !split.prefix.isEmpty {
                let engineCopy = self
                intermediate = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                    try engineCopy.evaluateRuleChainString(split.prefix, in: content)
                }
            }
            let jsOutput = try await LegadoJSSandbox.evaluateAsync(
                script: expandJSONPathPlaceholdersInScript(split.script, content: content),
                result: intermediate,
                config: config,
                parseResultAsJSON: false
            )

            // Fast path: JS returned a JSON array directly and name/url are simple JSON fields
            if split.suffix.isEmpty && canUseFastJSONField {
                let trimmed = jsOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("[") {
                    let engineCopy = self
                    return try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                        engineCopy.extractChaptersFromJSONArrayString(
                            trimmed,
                            nameRule: cleanNameRule,
                            urlRule: cleanURLRule,
                            fallbackURL: fallbackURL
                        )
                    }
                }
            }

            let items: [String]
            if !split.suffix.isEmpty {
                items = try await evaluateListAsync(rule: split.suffix, in: jsOutput)
            } else {
                items = try decodeJSListOutput(jsOutput)
            }
            return try await extractChaptersFromItemStrings(
                items,
                nameRule: cleanNameRule,
                urlRule: cleanURLRule,
                fallbackURL: fallbackURL
            )
        }

        // Fast path: static JSONPath list rule + simple JSON fields
        let engineCopy = self
        if canUseFastJSONField && isJSONRule(listRule) && !listRule.contains("||") && !listRule.contains("&&") {
            let shouldReverse = listRule.hasPrefix("-")
            let effectiveRule = shouldReverse ? String(listRule.dropFirst()).trimmingCharacters(in: .whitespaces) : listRule
            let cleanPath = stripPrefix(effectiveRule, prefixes: ["@json:", "json:"])
            return try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                guard let data = content.data(using: .utf8),
                      let root = try? JSONSerialization.jsonObject(with: data) else {
                    return []
                }
                let rawValues = engineCopy.resolveJSONPath(cleanPath, in: root)
                var objects: [Any] = []
                for v in rawValues {
                    if let arr = v as? [Any] { objects.append(contentsOf: arr) }
                    else { objects.append(v) }
                }
                if shouldReverse { objects.reverse() }
                return engineCopy.extractChaptersFromJSONObjects(
                    objects,
                    nameRule: cleanNameRule,
                    urlRule: cleanURLRule,
                    fallbackURL: fallbackURL
                )
            }
        }

        let items = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
            try engineCopy.evaluateStaticList(rule: listRule, in: content)
        }

        return try await extractChaptersFromItemStrings(
            items,
            nameRule: cleanNameRule,
            urlRule: cleanURLRule,
            fallbackURL: fallbackURL
        )
    }

    /// High-throughput background book list extraction for `ruleSearch` & `ruleExplore`.
    /// Compiles `jsLib` ONCE in a single reusable `LegadoJSSession` and avoids per-field JSON re-parsing.
    func extractBookResultsAsync(
        rule: LegadoRuleSearch,
        in content: String,
        sourceName: String,
        sourceIdentifier: String,
        limit: Int = 50
    ) async throws -> [SearchBookResult] {
        let items = try await evaluateListAsync(rule: rule.bookList, in: content)
        let limited = Array(items.prefix(limit))
        guard !limited.isEmpty else { return [] }

        let engineCopy = self
        return try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
            var sharedJSSession: LegadoJSSandbox.LegadoJSSession?
            func getSession() throws -> LegadoJSSandbox.LegadoJSSession {
                if let existing = sharedJSSession { return existing }
                let created = try LegadoJSSandbox.LegadoJSSession(config: engineCopy.config)
                sharedJSSession = created
                return created
            }

            func evalField(
                _ rawRule: String?,
                itemRaw: String,
                parsedJSON: Any?,
                isURL: Bool
            ) throws -> String {
                guard let trimmedRule = rawRule?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !trimmedRule.isEmpty else {
                    return ""
                }

                // Fast path 1: simple static JSON field directly on pre-parsed JSON object
                if let parsedJSON, engineCopy.isSimpleStaticJSONFieldRule(trimmedRule) {
                    let path = engineCopy.stripPrefix(trimmedRule, prefixes: ["@json:", "json:"])
                    let val: String
                    if !path.contains(".") && !path.contains("[") && !path.hasPrefix("$"),
                       let dict = parsedJSON as? [String: Any],
                       let direct = dict[path] {
                        val = engineCopy.stringifyJSONValue(direct).trimmingCharacters(in: .whitespacesAndNewlines)
                    } else {
                        val = engineCopy.resolveJSONPath(path, in: parsedJSON)
                            .map { engineCopy.stringifyJSONValue($0) }
                            .filter { !$0.isEmpty }
                            .joined(separator: "\n")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    return isURL ? engineCopy.resolveURL(val) : val
                }

                // Fast path 2: JS rule reusing ONE shared JSContext (avoids re-compiling 30KB+ jsLib 50 times!)
                if let split = engineCopy.extractJSSection(from: trimmedRule) {
                    let session = try getSession()
                    let jsOutput: String
                    if split.prefix.isEmpty, let parsedJSON {
                        jsOutput = try session.evaluate(script: expandJSONPathPlaceholdersInScript(split.script, content: itemRaw), jsonObject: parsedJSON)
                    } else {
                        var intermediate = itemRaw
                        if !split.prefix.isEmpty {
                            intermediate = try engineCopy.evaluateRuleChainString(split.prefix, in: itemRaw)
                        }
                        jsOutput = try session.evaluate(
                            script: expandJSONPathPlaceholdersInScript(split.script, content: itemRaw),
                            result: intermediate,
                            parseResultAsJSON: parsedJSON != nil && split.prefix.isEmpty
                        )
                    }
                    let finalOutput: String
                    if !split.suffix.isEmpty {
                        finalOutput = try engineCopy.evaluateString(rule: split.suffix, in: jsOutput, isURL: false)
                    } else {
                        finalOutput = jsOutput
                    }
                    let cleaned = finalOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                    return isURL ? engineCopy.resolveURL(cleaned) : cleaned
                }

                // Fallback: general template / XPath / CSS evaluation
                return try engineCopy.evaluateString(
                    rule: trimmedRule,
                    in: itemRaw,
                    isURL: isURL,
                    parseJSResultAsJSON: parsedJSON != nil
                )
            }

            var results: [SearchBookResult] = []
            results.reserveCapacity(limited.count)
            let sourceInAudioMode = (engineCopy.config.source?.isAudioSource == true)
                || LegadoProvider.isSourceInAudioMode(sourceURL: sourceIdentifier, store: engineCopy.config.store)

            for itemRaw in limited {
                try Task.checkCancellation()
                let trimmedItem = itemRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                let parsedJSON: Any? = (trimmedItem.hasPrefix("{") || trimmedItem.hasPrefix("["))
                    ? trimmedItem.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) }
                    : nil

                let title = try evalField(rule.name, itemRaw: itemRaw, parsedJSON: parsedJSON, isURL: false)
                let bookUrl = try evalField(rule.bookUrl, itemRaw: itemRaw, parsedJSON: parsedJSON, isURL: true)
                guard !title.isEmpty, !bookUrl.isEmpty else { continue }

                let author = (try? evalField(rule.author, itemRaw: itemRaw, parsedJSON: parsedJSON, isURL: false)) ?? ""
                let intro = (try? evalField(rule.intro, itemRaw: itemRaw, parsedJSON: parsedJSON, isURL: false)) ?? ""
                let cover = try? evalField(rule.coverUrl, itemRaw: itemRaw, parsedJSON: parsedJSON, isURL: true)
                let latest = try? evalField(rule.lastChapter, itemRaw: itemRaw, parsedJSON: parsedJSON, isURL: false)
                let isAudio = sourceInAudioMode || LegadoProvider.isAudioBookURL(bookUrl)
                let resolvedType: BookSourceType = {
                    if isAudio { return .legadoAudio }
                    if engineCopy.config.source?.isMangaSource == true
                        || LegadoProvider.isMangaBookURL(bookUrl)
                        || LegadoProvider.isSourceInMangaMode(sourceURL: sourceIdentifier, store: engineCopy.config.store) {
                        return .legadoManga
                    }
                    if engineCopy.config.source?.isVideoSource == true
                        || LegadoProvider.isVideoBookURL(bookUrl)
                        || LegadoProvider.isSourceInVideoMode(sourceURL: sourceIdentifier, store: engineCopy.config.store) {
                        return .legadoVideo
                    }
                    return .legadoSource
                }()

                results.append(SearchBookResult(
                    id: "legado:\(sourceIdentifier):\(bookUrl)",
                    title: title,
                    author: author.isEmpty ? "未知作者" : author,
                    intro: intro,
                    coverURL: (cover?.isEmpty == false) ? cover : nil,
                    bookURL: bookUrl,
                    tocURL: bookUrl,
                    latestChapter: (latest?.isEmpty == false) ? latest : nil,
                    sourceName: sourceName,
                    sourceIdentifier: sourceIdentifier,
                    sourceType: resolvedType
                ))
            }

            return results
        }
    }

    private func isSimpleStaticJSONFieldRule(_ rule: String) -> Bool {
        guard !rule.isEmpty else { return false }
        let complexTokens = ["<js>", "</js>", "@js:", "{{", "||", "&&", "##", "@css:", "css:", "@XPath:", "@xpath:", "xpath:", "/"]
        if complexTokens.contains(where: { rule.contains($0) }) { return false }
        return isJSONRule(rule) || isBareJSONKeyPath(rule)
    }

    private func extractChaptersFromJSONArrayString(
        _ jsonArrayString: String,
        nameRule: String,
        urlRule: String,
        fallbackURL: String
    ) -> [ChapterMeta] {
        guard let data = jsonArrayString.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return []
        }
        return extractChaptersFromJSONObjects(arr, nameRule: nameRule, urlRule: urlRule, fallbackURL: fallbackURL)
    }

    private func extractChaptersFromJSONObjects(
        _ objects: [Any],
        nameRule: String,
        urlRule: String,
        fallbackURL: String
    ) -> [ChapterMeta] {
        let namePath = stripPrefix(nameRule, prefixes: ["@json:", "json:"])
        let urlPath = stripPrefix(urlRule, prefixes: ["@json:", "json:"])
        let isSimpleNameKey = !namePath.contains(".") && !namePath.contains("[") && !namePath.hasPrefix("$")
        let isSimpleURLKey = !urlPath.isEmpty && !urlPath.contains(".") && !urlPath.contains("[") && !urlPath.hasPrefix("$")

        var chapters: [ChapterMeta] = []
        chapters.reserveCapacity(objects.count)

        for obj in objects {
            let name: String
            if isSimpleNameKey, let dict = obj as? [String: Any], let val = dict[namePath] {
                name = stringifyJSONValue(val).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                name = resolveJSONPath(namePath, in: obj)
                    .map { stringifyJSONValue($0) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !name.isEmpty else { continue }

            let rawURL: String
            if urlPath.isEmpty {
                rawURL = ""
            } else if isSimpleURLKey, let dict = obj as? [String: Any], let val = dict[urlPath] {
                rawURL = stringifyJSONValue(val).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                rawURL = resolveJSONPath(urlPath, in: obj)
                    .map { stringifyJSONValue($0) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let resolvedURL = rawURL.isEmpty ? fallbackURL : resolveURL(rawURL)
            chapters.append(ChapterMeta(
                index: chapters.count,
                title: name,
                url: resolvedURL.isEmpty ? fallbackURL : resolvedURL
            ))
        }
        return chapters
    }

    private func extractChaptersFromItemStrings(
        _ items: [String],
        nameRule: String,
        urlRule: String,
        fallbackURL: String
    ) async throws -> [ChapterMeta] {
        let engineCopy = self
        return try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
            var sharedJSSession: LegadoJSSandbox.LegadoJSSession?
            func getSession() throws -> LegadoJSSandbox.LegadoJSSession {
                if let existing = sharedJSSession { return existing }
                let created = try LegadoJSSandbox.LegadoJSSession(config: engineCopy.config)
                sharedJSSession = created
                return created
            }

            let nameJS = engineCopy.extractJSSection(from: nameRule)
            let urlJS = engineCopy.extractJSSection(from: urlRule)
            let isSimpleName = engineCopy.isSimpleStaticJSONFieldRule(nameRule)
            let isSimpleURL = !urlRule.isEmpty && engineCopy.isSimpleStaticJSONFieldRule(urlRule)
            let namePath = engineCopy.stripPrefix(nameRule, prefixes: ["@json:", "json:"])
            let urlPath = engineCopy.stripPrefix(urlRule, prefixes: ["@json:", "json:"])

            func evalFast(_ rawRule: String, jsSplit: JSSectionSplit?, isSimpleJSON: Bool, jsonPath: String, item: String, parsedJSON: Any?, isURL: Bool) throws -> String {
                if rawRule.isEmpty { return "" }
                if let parsedJSON, isSimpleJSON {
                    let val: String
                    if !jsonPath.contains(".") && !jsonPath.contains("[") && !jsonPath.hasPrefix("$"),
                       let dict = parsedJSON as? [String: Any],
                       let direct = dict[jsonPath] {
                        val = engineCopy.stringifyJSONValue(direct).trimmingCharacters(in: .whitespacesAndNewlines)
                    } else {
                        val = engineCopy.resolveJSONPath(jsonPath, in: parsedJSON)
                            .map { engineCopy.stringifyJSONValue($0) }
                            .filter { !$0.isEmpty }
                            .joined(separator: "\n")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    return isURL ? engineCopy.resolveURL(val) : val
                }
                if let split = jsSplit {
                    let session = try getSession()
                    let jsOut: String
                    if split.prefix.isEmpty, let parsedJSON {
                        jsOut = try session.evaluate(script: expandJSONPathPlaceholdersInScript(split.script, content: item), jsonObject: parsedJSON)
                    } else {
                        var intermediate = item
                        if !split.prefix.isEmpty {
                            intermediate = try engineCopy.evaluateRuleChainString(split.prefix, in: item)
                        }
                        jsOut = try session.evaluate(
                            script: expandJSONPathPlaceholdersInScript(split.script, content: item),
                            result: intermediate,
                            parseResultAsJSON: parsedJSON != nil && split.prefix.isEmpty
                        )
                    }
                    let finalOut = split.suffix.isEmpty
                        ? jsOut
                        : (try engineCopy.evaluateString(rule: split.suffix, in: jsOut, isURL: false))
                    let cleaned = finalOut.trimmingCharacters(in: .whitespacesAndNewlines)
                    return isURL ? engineCopy.resolveURL(cleaned) : cleaned
                }
                return try engineCopy.evaluateString(rule: rawRule, in: item, isURL: isURL, parseJSResultAsJSON: parsedJSON != nil)
            }

            var chapters: [ChapterMeta] = []
            chapters.reserveCapacity(items.count)
            for item in items {
                try Task.checkCancellation()
                let trimmedItem = item.trimmingCharacters(in: .whitespacesAndNewlines)
                let parsedJSON: Any? = (trimmedItem.hasPrefix("{") || trimmedItem.hasPrefix("["))
                    ? trimmedItem.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) }
                    : nil

                let name = try evalFast(nameRule, jsSplit: nameJS, isSimpleJSON: isSimpleName, jsonPath: namePath, item: item, parsedJSON: parsedJSON, isURL: false)
                guard !name.isEmpty else { continue }
                let url = try evalFast(urlRule, jsSplit: urlJS, isSimpleJSON: isSimpleURL, jsonPath: urlPath, item: item, parsedJSON: parsedJSON, isURL: true)

                // Skip volume separator entries whose JS/rule intentionally returned an empty chapter URL
                if url.isEmpty && !urlRule.isEmpty {
                    if let dict = parsedJSON as? [String: Any],
                       let isVol = dict["is_volume"] as? Bool, isVol {
                        continue
                    }
                }

                chapters.append(ChapterMeta(
                    index: chapters.count,
                    title: name,
                    url: url.isEmpty ? fallbackURL : url
                ))
            }
            return chapters
        }
    }

    func resolveURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:") {
            return trimmed
        }
        guard let base = URL(string: baseUrl),
              base.scheme?.lowercased() == "http" || base.scheme?.lowercased() == "https",
              let resolved = URL(string: trimmed, relativeTo: base)?.absoluteString else {
            return trimmed
        }
        return resolved
    }

    // MARK: - Static List Evaluation

    private func evaluateStaticList(rule rawRule: String, in content: String) throws -> [String] {
        let alternatives = splitTopLevel(rawRule, token: "||", stopAtRegex: true)
        if alternatives.count > 1 {
            for branch in alternatives {
                let items = try evaluateStaticList(rule: branch.trimmingCharacters(in: .whitespaces), in: content)
                if !items.isEmpty { return items }
            }
            return []
        }

        let concatenated = splitTopLevel(rawRule, token: "&&", stopAtRegex: true)
        if concatenated.count > 1 {
            var merged: [String] = []
            for branch in concatenated {
                merged.append(contentsOf: try evaluateStaticList(rule: branch.trimmingCharacters(in: .whitespaces), in: content))
            }
            return merged
        }

        var shouldReverse = false
        var rule = rawRule
        if rule.hasPrefix("-") {
            shouldReverse = true
            rule = String(rule.dropFirst()).trimmingCharacters(in: .whitespaces)
        }

        let items: [String]
        if isJSONRule(rule) {
            items = evaluateJSONPathList(rule: stripPrefix(rule, prefixes: ["@json:", "json:"]), in: content)
        } else if isXPathRule(rule) {
            let translated = translateXPath(stripPrefix(rule, prefixes: ["@XPath:", "@xpath:", "xpath:"]))
            items = try selectHTMLFragments(selectorChain: translated.selector, in: content)
        } else {
            let cssRule = stripPrefix(rule, prefixes: ["@css:", "css:"])
            items = try selectHTMLFragments(selectorChain: cssRule, in: content)
        }

        return shouldReverse ? Array(items.reversed()) : items
    }

    private func decodeJSListOutput(_ jsOutput: String) throws -> [String] {
        let trimmed = jsOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            return arr.map { stringifyJSONValue($0) }
        }
        return trimmed.isEmpty ? [] : [trimmed]
    }

    // MARK: - Combinators & Regex

    private func evaluateRuleChainString(_ rule: String, in content: String) throws -> String {
        let alternatives = splitTopLevel(rule, token: "||", stopAtRegex: true)
        if alternatives.count > 1 {
            for branch in alternatives {
                let val = try evaluateRuleChainString(branch.trimmingCharacters(in: .whitespaces), in: content)
                if !val.isEmpty { return val }
            }
            return ""
        }

        let concatenated = splitTopLevel(rule, token: "&&", stopAtRegex: true)
        if concatenated.count > 1 {
            let parts = try concatenated.map {
                try evaluateRuleChainString($0.trimmingCharacters(in: .whitespaces), in: content)
            }.filter { !$0.isEmpty }
            return parts.joined(separator: "\n")
        }

        let (baseRule, regexPattern, regexReplacement) = splitRegexSuffix(rule)
        var extracted: String

        let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let isJSONContent = trimmedContent.hasPrefix("{") || trimmedContent.hasPrefix("[")

        if baseRule.isEmpty {
            extracted = content
        } else if isJSONRule(baseRule) {
            let path = stripPrefix(baseRule, prefixes: ["@json:", "json:"])
            extracted = evaluateJSONPathString(rule: path, in: content)
        } else if isJSONContent && isBareJSONKeyPath(baseRule) {
            extracted = evaluateJSONPathString(rule: baseRule, in: content)
        } else if isXPathRule(baseRule) {
            let xpath = stripPrefix(baseRule, prefixes: ["@XPath:", "@xpath:", "xpath:"])
            let translated = translateXPath(xpath)
            extracted = try extractHTMLString(selectorChain: translated.selector, attribute: translated.attribute, in: content)
        } else {
            let cssRule = stripPrefix(baseRule, prefixes: ["@css:", "css:"])
            extracted = try extractHTMLString(selectorChain: cssRule, attribute: nil, in: content)
        }

        if let pattern = regexPattern, !pattern.isEmpty {
            extracted = applyRegex(pattern: pattern, replacement: regexReplacement ?? "", to: extracted)
        }

        return extracted
    }

    private func splitRegexSuffix(_ rule: String) -> (base: String, pattern: String?, replacement: String?) {
        let parts = splitTopLevel(rule, token: "##", maximumSplits: 1)
        guard parts.count > 1 else { return (rule, nil, nil) }
        let base = parts[0].trimmingCharacters(in: .whitespaces)
        let suffix = parts[1]
        var cursor = suffix.startIndex
        var escaped = false
        var characterClassDepth = 0
        var groupDepth = 0
        while cursor < suffix.endIndex {
            let ch = suffix[cursor]
            if escaped { escaped = false }
            else if ch == "\\" { escaped = true }
            else if ch == "[" { characterClassDepth += 1 }
            else if characterClassDepth > 0 {
                if ch == "]" { characterClassDepth -= 1 }
            }
            else if ch == "(" { groupDepth += 1 }
            else if ch == ")" { groupDepth = max(0, groupDepth - 1) }
            else if groupDepth == 0 && suffix[cursor...].hasPrefix("##") {
                let replacementStart = suffix.index(cursor, offsetBy: 2)
                return (base, String(suffix[..<cursor]), String(suffix[replacementStart...]))
            }
            cursor = suffix.index(after: cursor)
        }
        return (base, suffix, "")
    }

    /// Rule combinators have meaning only outside quoted selectors/predicates and balanced
    /// groups. A regex suffix consumes the rest of its branch; replacement text is opaque.
    private func splitTopLevel(_ text: String, token: String, stopAtRegex: Bool = false, maximumSplits: Int = .max, recognizeQuotes: Bool = true) -> [String] {
        var parts: [String] = []
        var start = text.startIndex
        var cursor = start
        var stack: [Character] = []
        var quote: Character?
        var escaped = false
        while cursor < text.endIndex {
            let ch = text[cursor]
            if escaped { escaped = false }
            else if ch == "\\" { escaped = true }
            else if let activeQuote = quote { if ch == activeQuote { quote = nil } }
            else if recognizeQuotes && (ch == "'" || ch == "\"") { quote = ch }
            else if stack.isEmpty && stopAtRegex && text[cursor...].hasPrefix("##") { break }
            else if stack.isEmpty && text[cursor...].hasPrefix(token) {
                parts.append(String(text[start..<cursor]))
                cursor = text.index(cursor, offsetBy: token.count)
                start = cursor
                if parts.count == maximumSplits { break }
                continue
            }
            else if ch == "[" || ch == "(" || ch == "{" { stack.append(ch) }
            else if ch == "]" || ch == ")" || ch == "}" { if !stack.isEmpty { stack.removeLast() } }
            cursor = text.index(after: cursor)
        }
        parts.append(String(text[start...]))
        return parts
    }

    func applyRegex(pattern: String, replacement: String, to input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return input
        }
        let source = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: source.length))
        var output = ""
        var end = 0
        for match in matches {
            output += source.substring(with: NSRange(location: end, length: match.range.location - end))
            var index = replacement.startIndex
            while index < replacement.endIndex {
                let ch = replacement[index]
                let next = replacement.index(after: index)
                if ch == "\\", next < replacement.endIndex {
                    output.append(replacement[next])
                    index = replacement.index(after: next)
                    continue
                }
                if ch == "$", next < replacement.endIndex {
                    if replacement[next] == "$" {
                        output.append("$")
                        index = replacement.index(after: next)
                        continue
                    }
                    var cursor = next
                    var group = 0
                    var valid: (Int, String.Index)?
                    while cursor < replacement.endIndex, let digit = replacement[cursor].wholeNumberValue, digit < 10 {
                        guard group <= (Int.max - digit) / 10 else { break }
                        group = group * 10 + digit
                        cursor = replacement.index(after: cursor)
                        if group < match.numberOfRanges { valid = (group, cursor) }
                        else { break }
                    }
                    if let (group, cursor) = valid {
                        let range = match.range(at: group)
                        if range.location != NSNotFound { output += source.substring(with: range) }
                        index = cursor
                        continue
                    }
                }
                output.append(ch)
                index = next
            }
            end = NSMaxRange(match.range)
        }
        return output + source.substring(from: end)
    }

    // MARK: - JS Extraction & Template Expansion

    private struct JSSectionSplit {
        let prefix: String
        let script: String
        let suffix: String
    }

    private func extractJSSection(from rule: String) -> JSSectionSplit? {
        if let start = rule.range(of: "<js>"),
           let end = rule.range(of: "</js>", range: start.upperBound..<rule.endIndex) {
            let prefix = String(rule[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let script = String(rule[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = String(rule[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return JSSectionSplit(prefix: prefix, script: script, suffix: suffix)
        }
        if let range = rule.range(of: "@js:") {
            let prefix = String(rule[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let script = String(rule[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return JSSectionSplit(prefix: prefix, script: script, suffix: "")
        }
        return nil
    }

    private enum InterpolationMode { case code, quoted(Character), lineComment, blockComment, regex }

    private func expandJSONPathPlaceholdersInScript(_ script: String, content: String) throws -> String {
        guard script.contains("{{"), let data = content.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data),
              let regex = try? NSRegularExpression(pattern: #"\{\{(\$\.[^}]+|@json:[^}]+)\}\}"#) else { return script }
        let matches = regex.matches(in: script, range: NSRange(script.startIndex..., in: script))
        guard !matches.isEmpty else { return script }
        let table = "__legadoData_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        var values: [Any] = []
        var replacements: [String.Index: (String.Index, String)] = [:]
        var insertions: [String.Index: String] = [:]
        struct Literal { let start: String.Index; var interpolated = false }
        var literals: [Literal] = []
        var mode = InterpolationMode.code
        var escaped = false
        var regexClass = false
        var canEndExpression = false
        var templateDepths: [Int] = []

        // This lexer selects context; JSC remains the parser. Remote text is NEVER emitted
        // here: even an unsupported/ambiguous rule can only reference a fixed data slot.
        func scan(_ text: Substring) {
            var index = text.startIndex
            while index < text.endIndex {
                let ch = text[index]
                let next = text.index(after: index)
                switch mode {
                case .lineComment:
                    if ch == "\n" || ch == "\r" { mode = .code }
                case .blockComment:
                    if ch == "*", next < text.endIndex, text[next] == "/" {
                        mode = .code; index = text.index(after: next); continue
                    }
                case .quoted(let quote):
                    if escaped { escaped = false }
                    else if ch == "\\" { escaped = true }
                    else if ch == quote {
                        if let literal = literals.popLast(), literal.interpolated {
                            insertions[literal.start, default: ""] += "("
                            insertions[next, default: ""] += ")"
                        }
                        mode = .code; canEndExpression = true
                    } else if quote == "`", ch == "$", next < text.endIndex, text[next] == "{" {
                        templateDepths.append(0); mode = .code; canEndExpression = false
                        index = text.index(after: next); continue
                    }
                case .regex:
                    if escaped { escaped = false }
                    else if ch == "\\" { escaped = true }
                    else if ch == "[" { regexClass = true }
                    else if ch == "]" { regexClass = false }
                    else if ch == "/" && !regexClass { mode = .code; canEndExpression = true }
                case .code:
                    if ch == "/", next < text.endIndex, text[next] == "/" {
                        mode = .lineComment; index = text.index(after: next); continue
                    }
                    if ch == "/", next < text.endIndex, text[next] == "*" {
                        mode = .blockComment; index = text.index(after: next); continue
                    }
                    if ch == "'" || ch == "\"" || ch == "`" {
                        literals.append(Literal(start: index)); mode = .quoted(ch); escaped = false
                    } else if ch == "/" {
                        if !canEndExpression { mode = .regex; regexClass = false; escaped = false }
                        else { canEndExpression = false }
                    } else if ch == "{" {
                        if !templateDepths.isEmpty { templateDepths[templateDepths.count - 1] += 1 }
                        canEndExpression = false
                    } else if ch == "}", let depth = templateDepths.last {
                        if depth == 0 { templateDepths.removeLast(); mode = .quoted("`") }
                        else { templateDepths[templateDepths.count - 1] -= 1 }
                        canEndExpression = true
                    } else if ch.isLetter || ch == "_" || ch == "$" || ch.isNumber {
                        var end = next
                        while end < text.endIndex, text[end].isLetter || text[end].isNumber || text[end] == "_" || text[end] == "$" { end = text.index(after: end) }
                        let word = String(text[index..<end])
                        canEndExpression = !["return", "throw", "case", "typeof", "void", "delete", "new", "in", "instanceof", "yield", "await"].contains(word)
                        index = end; continue
                    } else if !ch.isWhitespace { canEndExpression = ch == ")" || ch == "]" || ch == "}" }
                }
                index = next
            }
        }

        var cursor = script.startIndex
        for match in matches {
            guard let full = Range(match.range, in: script), let expr = Range(match.range(at: 1), in: script) else { continue }
            scan(script[cursor..<full.lowerBound])
            let path = stripPrefix(String(script[expr]), prefixes: ["@json:", "json:"])
            let resolved = resolveJSONPath(path, in: root)
            let value: Any
            if resolved.count == 1 { value = resolved[0] }
            else if resolved.isEmpty { value = "" }
            else { value = resolved }
            let reference = "\(table)[\(values.count)]"
            switch mode {
            case .code:
                values.append(value)
                replacements[full.lowerBound] = (full.upperBound, "(" + reference + ")")
                canEndExpression = true
            case .quoted(let quote):
                var start = full.lowerBound
                if escaped { start = script.index(before: start); escaped = false }
                values.append((value as? String) ?? jsonScriptLiteral(value))
                if !literals.isEmpty { literals[literals.count - 1].interpolated = true }
                replacements[start] = (full.upperBound, "\(quote) + \(reference) + \(quote)")
            case .lineComment, .blockComment:
                scan(script[full])
            case .regex:
                throw BookProviderError.parseError("正则字面量中的 JSONPath 模板不受支持，请使用 RegExp({{...}})")
            }
            cursor = full.upperBound
        }
        scan(script[cursor...])
        var output = ""
        cursor = script.startIndex
        while cursor < script.endIndex {
            output += insertions[cursor] ?? ""
            if let (end, replacement) = replacements[cursor] { output += replacement; cursor = end }
            else { output.append(script[cursor]); cursor = script.index(after: cursor) }
        }
        output += insertions[script.endIndex] ?? ""
        guard !values.isEmpty else { return output }
        // JSON.parse consumes a JSON STRING literal in a known context. Its result is
        // bound once; no remote quote, control, template expansion or identifier is source.
        return "const \(table) = JSON.parse(\(jsonScriptLiteral(jsonScriptLiteral(values))));\n" + output
    }

    private func jsonScriptLiteral(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys]),
              let literal = String(data: data, encoding: .utf8) else { return "\"\"" }
        return literal.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
    }

    private func expandTemplates(
        in template: String,
        content: String,
        preserveNetworkPlaceholders: Bool
    ) throws -> String {
        let chars = Array(template)
        let count = chars.count
        var output = ""
        var i = 0

        let trimmedContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let isJSONContent = trimmedContent.hasPrefix("{") || trimmedContent.hasPrefix("[")
        var sharedSession: LegadoJSSandbox.LegadoJSSession?

        while i < count {
            if i + 1 < count && chars[i] == "{" && chars[i + 1] == "{" {
                let exprStart = i + 2
                var j = exprStart
                var braceDepth = 0
                var quoteChar: Character?
                var foundEnd: Int?

                while j < count {
                    let ch = chars[j]
                    if let q = quoteChar {
                        if ch == "\\" && j + 1 < count {
                            j += 2
                            continue
                        }
                        if ch == q { quoteChar = nil }
                    } else {
                        if ch == "'" || ch == "\"" || ch == "`" {
                            quoteChar = ch
                        } else if ch == "{" {
                            braceDepth += 1
                        } else if ch == "}" {
                            if braceDepth == 0 && j + 1 < count && chars[j + 1] == "}" {
                                foundEnd = j
                                break
                            } else if braceDepth > 0 {
                                braceDepth -= 1
                            }
                        }
                    }
                    j += 1
                }

                if let endIdx = foundEnd {
                    let expr = String(chars[exprStart..<endIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let evaluated = try evaluateTemplateExpression(
                        expr,
                        in: content,
                        isJSONContent: isJSONContent,
                        preserveNetworkPlaceholders: preserveNetworkPlaceholders,
                        sharedSession: &sharedSession
                    )
                    output.append(evaluated)
                    i = endIdx + 2
                    continue
                }
            }
            output.append(chars[i])
            i += 1
        }
        return output
    }

    private func evaluateTemplateExpression(
        _ expr: String,
        in content: String,
        isJSONContent: Bool,
        preserveNetworkPlaceholders: Bool,
        sharedSession: inout LegadoJSSandbox.LegadoJSSession?
    ) throws -> String {
        if preserveNetworkPlaceholders && (expr == "key" || expr == "page") {
            return "{{\(expr)}}"
        }
        if expr == "key" { return config.keyword }
        if expr == "page" { return "\(config.page)" }
        if expr == "baseUrl" { return config.baseUrl }

        if isJSONRule(expr) {
            return evaluateJSONPathString(rule: stripPrefix(expr, prefixes: ["@json:", "json:"]), in: content)
        }
        if isXPathRule(expr) || expr.hasPrefix("@css:") || expr.hasPrefix("css:") {
            return try evaluateRuleChainString(expr, in: content)
        }
        if looksLikeJSExpression(expr) {
            let session: LegadoJSSandbox.LegadoJSSession
            if let existing = sharedSession {
                session = existing
            } else {
                let created = try LegadoJSSandbox.LegadoJSSession(config: config)
                sharedSession = created
                session = created
            }
            return try session.evaluate(
                script: expr,
                result: content,
                parseResultAsJSON: isJSONContent
            )
        }
        let chainVal = (try? evaluateRuleChainString(expr, in: content)) ?? ""
        if !chainVal.isEmpty {
            return chainVal
        }
        let session: LegadoJSSandbox.LegadoJSSession
        if let existing = sharedSession {
            session = existing
        } else if let created = try? LegadoJSSandbox.LegadoJSSession(config: config) {
            sharedSession = created
            session = created
        } else {
            return ""
        }
        return (try? session.evaluate(
            script: expr,
            result: content,
            parseResultAsJSON: isJSONContent
        )) ?? ""
    }

    private func looksLikeJSExpression(_ expr: String) -> Bool {
        let jsMarkers = ["source.", "java.", "cookie.", "cache.", "book.", "chapter.", "baseUrl", "function", "=>", "??", "(", "?", "+"]
        return jsMarkers.contains { expr.contains($0) }
    }

    private func isBareJSONKeyPath(_ rule: String) -> Bool {
        guard !rule.isEmpty else { return false }
        if rule.hasPrefix(".") || rule.hasPrefix("#") || rule.hasPrefix("/") { return false }
        if rule.contains("@") || rule.contains("/") || rule.contains(" ") || rule.contains(":") { return false }
        return true
    }

    // MARK: - HTML / CSS / Legado Shorthand

    private func selectHTMLFragments(selectorChain: String, in html: String) throws -> [String] {
        let doc = try SwiftSoup.parseBodyFragment(html, baseUrl)
        guard let root = doc.body() else { return [] }
        let elements = try resolveElements(chain: selectorChain, from: [root])
        return try elements.map { try $0.outerHtml() }
    }

    private func extractHTMLString(selectorChain: String, attribute forcedAttr: String?, in html: String) throws -> String {
        let doc = try SwiftSoup.parseBodyFragment(html, baseUrl)
        guard let root = doc.body() else { return "" }

        var parts = selectorChain.components(separatedBy: "@").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var attr = forcedAttr

        if attr == nil, let last = parts.last, isTerminalAttributeToken(last) {
            attr = parts.removeLast()
        }

        let elements: [Element]
        if parts.isEmpty {
            elements = [root]
        } else {
            elements = try resolveElements(chain: parts.joined(separator: "@"), from: [root])
        }

        guard !elements.isEmpty else { return "" }

        let targetAttr = attr ?? "text"
        switch targetAttr.lowercased() {
        case "text":
            let lines = try elements.map { try extractCleanText(from: $0) }.filter { !$0.isEmpty }
            return lines.joined(separator: "\n")
        case "textnodes":
            let texts = elements.flatMap { $0.textNodes().map { $0.text().trimmingCharacters(in: .whitespacesAndNewlines) } }.filter { !$0.isEmpty }
            return texts.joined(separator: "\n")
        case "owntext":
            return elements.map { $0.ownText().trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
        case "html":
            return try elements.map { try $0.html() }.joined(separator: "\n")
        case "outerhtml", "all":
            return try elements.map { try $0.outerHtml() }.joined(separator: "\n")
        default:
            for el in elements {
                let v = try el.attr(targetAttr).trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { return v }
                // When evaluating bare attributes (`href` / `src`) on an HTML fragment like `<a href="...">`,
                // SwiftSoup wraps it inside `<body>`, so check the first child element as well.
                if parts.isEmpty, let firstChild = el.children().first() {
                    let childVal = try firstChild.attr(targetAttr).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !childVal.isEmpty { return childVal }
                }
            }
            return ""
        }
    }

    private func extractCleanText(from element: Element) throws -> String {
        guard let clone = element.copy() as? Element else {
            return try element.text()
        }
        try clone.select("script, style").remove()
        for br in try clone.select("br") {
            try br.after("\n")
        }
        let blocks = try clone.select("p, div")
        if blocks.size() > 1 {
            var lines: [String] = []
            for block in blocks {
                if try block.select("p, div").size() <= 1 {
                    let t = try block.text().trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { lines.append(t) }
                }
            }
            if !lines.isEmpty {
                return lines.joined(separator: "\n")
            }
        }
        return try clone.text().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isTerminalAttributeToken(_ token: String) -> Bool {
        let lower = token.lowercased()
        let known: Set<String> = [
            "text", "textnodes", "owntext", "html", "outerhtml", "all",
            "href", "src", "data-src", "data-original", "title", "alt", "content", "value"
        ]
        if known.contains(lower) { return true }
        return !token.contains(".") && !token.contains("#") && !token.contains("[") && !token.contains(" ") && !token.contains(">") && !token.contains(":") && !token.contains("!")
    }

    private func resolveElements(chain: String, from roots: [Element]) throws -> [Element] {
        let steps = chain.components(separatedBy: "@").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var current = roots

        for step in steps {
            let (cssSelector, includeIndex, excludeIndices) = parseLegadoSelectorStep(step)
            var next: [Element] = []

            for el in current {
                let matched: [Element]
                if cssSelector.isEmpty {
                    matched = [el]
                } else {
                    matched = try el.select(cssSelector).array()
                }
                next.append(contentsOf: filterElements(matched, includeIndex: includeIndex, excludeIndices: excludeIndices))
            }
            current = next
            if current.isEmpty { break }
        }

        return current
    }

    private func parseLegadoSelectorStep(_ rawStep: String) -> (css: String, includeIndex: Int?, excludeIndices: Set<Int>) {
        var step = rawStep
        var excludeIndices: Set<Int> = []

        if let bangIdx = step.firstIndex(of: "!") {
            let suffix = String(step[step.index(after: bangIdx)...])
            step = String(step[..<bangIdx])
            for token in suffix.components(separatedBy: CharacterSet(charactersIn: ":,")) {
                if let idx = Int(token.trimmingCharacters(in: .whitespaces)) {
                    excludeIndices.insert(idx)
                }
            }
        }

        if step == "children" {
            return (":root > *", nil, excludeIndices)
        }

        let prefixes: [(prefix: String, transform: (String) -> String)] = [
            ("class.", { name in
                name.split(separator: " ").map { ".\($0)" }.joined()
            }),
            ("id.", { "#\($0)" }),
            ("tag.", { $0 }),
            ("text.", { ":contains(\($0))" })
        ]

        for item in prefixes {
            if step.hasPrefix(item.prefix) {
                let remainder = String(step.dropFirst(item.prefix.count))
                let (core, index) = splitTrailingIndex(remainder)
                return (item.transform(core), index, excludeIndices)
            }
        }

        let (core, index) = splitTrailingIndex(step)
        return (core, index, excludeIndices)
    }

    private func splitTrailingIndex(_ text: String) -> (core: String, index: Int?) {
        guard let lastDot = text.lastIndex(of: ".") else {
            return (text, nil)
        }
        let tail = String(text[text.index(after: lastDot)...])
        if let idx = Int(tail), !tail.isEmpty {
            let head = String(text[..<lastDot])
            if !head.isEmpty {
                return (head, idx)
            }
        }
        return (text, nil)
    }

    private func filterElements(_ elements: [Element], includeIndex: Int?, excludeIndices: Set<Int>) -> [Element] {
        var result = elements
        if !excludeIndices.isEmpty {
            let count = result.count
            let resolvedExcludes = Set(excludeIndices.map { $0 < 0 ? count + $0 : $0 })
            result = result.enumerated().compactMap { idx, el in
                resolvedExcludes.contains(idx) ? nil : el
            }
        }
        if let includeIndex {
            let resolved = includeIndex < 0 ? result.count + includeIndex : includeIndex
            if result.indices.contains(resolved) {
                return [result[resolved]]
            }
            return []
        }
        return result
    }

    // MARK: - Lightweight XPath Translator

    private func isXPathRule(_ rule: String) -> Bool {
        rule.hasPrefix("//") || rule.hasPrefix("./") || rule.hasPrefix("@XPath:") || rule.hasPrefix("@xpath:") || rule.hasPrefix("xpath:")
    }

    func translateXPath(_ rawXPath: String) -> (selector: String, attribute: String?) {
        var path = rawXPath.trimmingCharacters(in: .whitespacesAndNewlines)
        var attribute: String?

        if path.hasSuffix("/text()") {
            attribute = "text"
            path = String(path.dropLast("/text()".count))
        } else if let attrRange = path.range(of: #"/(@[a-zA-Z0-9_\-]+)$"#, options: .regularExpression) {
            let attrSegment = String(path[attrRange])
            attribute = String(attrSegment.dropFirst(2))
            path = String(path[..<attrRange.lowerBound])
        } else if path.hasPrefix("@") {
            return ("", String(path.dropFirst()))
        }

        if path.hasPrefix("./") { path = String(path.dropFirst(2)) }
        if path.hasPrefix("//") { path = String(path.dropFirst(2)) }
        if path.hasPrefix("/") { path = String(path.dropFirst(1)) }

        let descendantGroups = path.components(separatedBy: "//")
        let cssGroups = descendantGroups.map { group -> String in
            let segments = group.components(separatedBy: "/").filter { !$0.isEmpty }
            return segments.map { translateXPathSegment($0) }.joined(separator: " > ")
        }.filter { !$0.isEmpty }

        return (cssGroups.joined(separator: " "), attribute)
    }

    private func translateXPathSegment(_ segment: String) -> String {
        var result = segment
        if let regex = try? NSRegularExpression(pattern: #"\[contains\(@([a-zA-Z0-9_\-]+)\s*,\s*['"]([^'"]+)['"]\)\]"#) {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "[$1*=\"$2\"]")
        }
        if let regex = try? NSRegularExpression(pattern: #"\[@([a-zA-Z0-9_\-]+)=['"]([^'"]+)['"]\]"#) {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "[$1=\"$2\"]")
        }
        if let regex = try? NSRegularExpression(pattern: #"\[(\d+)\]"#) {
            let range = NSRange(location: 0, length: (result as NSString).length)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: ":nth-of-type($1)")
        }
        return result
    }

    // MARK: - Lightweight JSONPath Evaluator

    private func isJSONRule(_ rule: String) -> Bool {
        rule.hasPrefix("$.") || rule.hasPrefix("$[") || rule.hasPrefix("@json:") || rule.hasPrefix("json:")
    }

    private func evaluateJSONPathList(rule: String, in jsonString: String) -> [String] {
        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        let values = resolveJSONPath(rule, in: root)
        var serialized: [String] = []
        for value in values {
            if let arr = value as? [Any] {
                for item in arr {
                    serialized.append(stringifyJSONValue(item))
                }
            } else {
                serialized.append(stringifyJSONValue(value))
            }
        }
        return serialized
    }

    private func evaluateJSONPathString(rule: String, in jsonString: String) -> String {
        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return ""
        }
        let values = resolveJSONPath(rule, in: root)
        return values.map { stringifyJSONValue($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func resolveJSONPath(_ rawPath: String, in root: Any) -> [Any] {
        var path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if path == "$" { return [root] }
        if path.hasPrefix("$") { path = String(path.dropFirst()) }

        var current: [Any] = [root]
        var cursor = path.startIndex

        while cursor < path.endIndex {
            if path[cursor...].hasPrefix("..") {
                cursor = path.index(cursor, offsetBy: 2)
                let key = readIdentifier(in: path, from: &cursor)
                guard !key.isEmpty else { break }
                current = current.flatMap { collectRecursive(key: key, in: $0) }
                continue
            }

            if path[cursor] == "." {
                cursor = path.index(after: cursor)
                if cursor < path.endIndex && path[cursor] == "*" {
                    cursor = path.index(after: cursor)
                    current = current.flatMap { expandWildcard($0) }
                } else {
                    let key = readIdentifier(in: path, from: &cursor)
                    guard !key.isEmpty else { break }
                    current = current.compactMap { ($0 as? [String: Any])?[key] }
                }
                continue
            }

            if path[cursor] == "[" {
                cursor = path.index(after: cursor)
                guard let close = findMatchingClosingBracket(in: path, from: cursor) else { break }
                let token = String(path[cursor..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                cursor = path.index(after: close)

                if token == "*" {
                    current = current.flatMap { expandWildcard($0) }
                } else if token.hasPrefix("?(") && token.hasSuffix(")") {
                    let expr = String(token.dropFirst(2).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                    current = current.flatMap { applyJSONFilter(expr, to: $0) }
                } else if let idx = Int(token) {
                    current = current.compactMap { item -> Any? in
                        guard let arr = item as? [Any] else { return nil }
                        let resolved = idx < 0 ? arr.count + idx : idx
                        return arr.indices.contains(resolved) ? arr[resolved] : nil
                    }
                } else {
                    let key = token.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
                    current = current.compactMap { ($0 as? [String: Any])?[key] }
                }
                continue
            }

            let key = readIdentifier(in: path, from: &cursor)
            if key.isEmpty { break }
            current = current.compactMap { ($0 as? [String: Any])?[key] }
        }

        return current
    }

    private func findMatchingClosingBracket(in text: String, from start: String.Index) -> String.Index? {
        var idx = start
        var depth = 0
        var quote: Character?
        var escaped = false
        while idx < text.endIndex {
            let ch = text[idx]
            if escaped { escaped = false }
            else if ch == "\\" { escaped = true }
            else if let q = quote {
                if ch == q { quote = nil }
            } else {
                if ch == "'" || ch == "\"" {
                    quote = ch
                } else if ch == "[" {
                    depth += 1
                } else if ch == "]" {
                    if depth == 0 { return idx }
                    depth -= 1
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private func applyJSONFilter(_ predicate: String, to node: Any) -> [Any] {
        let candidates: [Any]
        if let arr = node as? [Any] {
            candidates = arr
        } else if node is [String: Any] {
            candidates = [node]
        } else {
            return []
        }
        return candidates.filter { matchesJSONPredicate(predicate, item: $0) }
    }

    private func matchesJSONPredicate(_ predicate: String, item: Any) -> Bool {
        var trimmed = predicate.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("("), trimmed.hasSuffix(")"),
              splitTopLevel(String(trimmed.dropFirst()), token: ")", maximumSplits: 1).last == "" {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let alternatives = splitTopLevel(trimmed, token: "||")
        if alternatives.count > 1 {
            return alternatives.contains { matchesJSONPredicate($0, item: item) }
        }
        let conjunctions = splitTopLevel(trimmed, token: "&&")
        if conjunctions.count > 1 {
            return conjunctions.allSatisfy { matchesJSONPredicate($0, item: item) }
        }

        let operators = ["==", "!=", ">=", "<=", ">", "<"]
        for op in operators {
            let operands = splitTopLevel(trimmed, token: op, maximumSplits: 1)
            if operands.count == 2 {
                let lhs = operands[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let rhs = operands[1].trimmingCharacters(in: .whitespacesAndNewlines)
                let lhsVal = resolveFilterOperand(lhs, item: item)
                let rhsVal = resolveFilterOperand(rhs, item: item)
                return compareFilterValues(lhsVal, rhsVal, op: op)
            }
        }

        // Bare truthy check e.g. `@.isVip`
        guard let val = resolveFilterOperand(trimmed, item: item) else { return false }
        if let b = val as? Bool { return b }
        if let n = val as? NSNumber { return n.doubleValue != 0 }
        if let s = val as? String { return !s.isEmpty }
        return true
    }

    private func resolveFilterOperand(_ token: String, item: Any) -> Any? {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("@.") {
            let subPath = String(t.dropFirst(2))
            return resolveJSONPath(subPath, in: item).first
        }
        if t == "@" { return item }
        if (t.hasPrefix("'") && t.hasSuffix("'")) || (t.hasPrefix("\"") && t.hasSuffix("\"")) {
            return String(t.dropFirst().dropLast())
        }
        if t == "true" { return true }
        if t == "false" { return false }
        if t == "null" { return nil }
        if let num = Double(t) { return NSNumber(value: num) }
        return t
    }

    private func compareFilterValues(_ lhs: Any?, _ rhs: Any?, op: String) -> Bool {
        if lhs == nil && rhs == nil { return op == "==" }
        guard let lhs, let rhs else { return op == "!=" }

        if let ln = asNumericDouble(lhs), let rn = asNumericDouble(rhs) {
            switch op {
            case "==": return ln == rn
            case "!=": return ln != rn
            case ">": return ln > rn
            case ">=": return ln >= rn
            case "<": return ln < rn
            case "<=": return ln <= rn
            default: return false
            }
        }

        let ls = stringifyJSONValue(lhs)
        let rs = stringifyJSONValue(rhs)
        switch op {
        case "==": return ls == rs
        case "!=": return ls != rs
        case ">": return ls > rs
        case ">=": return ls >= rs
        case "<": return ls < rs
        case "<=": return ls <= rs
        default: return false
        }
    }

    private func asNumericDouble(_ value: Any) -> Double? {
        if let n = value as? NSNumber {
            // Distinguish Bool from NSNumber cleanly
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? 1 : 0 }
            return n.doubleValue
        }
        if let s = value as? String { return Double(s) }
        return nil
    }

    private func readIdentifier(in text: String, from cursor: inout String.Index) -> String {
        let start = cursor
        while cursor < text.endIndex, text[cursor] != ".", text[cursor] != "[" {
            cursor = text.index(after: cursor)
        }
        return String(text[start..<cursor])
    }

    private func expandWildcard(_ node: Any) -> [Any] {
        if let arr = node as? [Any] { return arr }
        if let dict = node as? [String: Any] { return Array(dict.values) }
        return []
    }

    private func collectRecursive(key: String, in node: Any) -> [Any] {
        var found: [Any] = []
        if let dict = node as? [String: Any] {
            if let direct = dict[key] { found.append(direct) }
            for value in dict.values {
                found.append(contentsOf: collectRecursive(key: key, in: value))
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                found.append(contentsOf: collectRecursive(key: key, in: item))
            }
        }
        return found
    }

    private func stringifyJSONValue(_ value: Any) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return ""
    }

    private func stripPrefix(_ text: String, prefixes: [String]) -> String {
        for p in prefixes {
            if text.hasPrefix(p) {
                return String(text.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return text
    }
}
