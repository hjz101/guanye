import Foundation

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
                intermediate = try evaluatePrefixRule(split.prefix, in: content)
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
                intermediate = try evaluatePrefixRule(split.prefix, in: content)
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
                let engineCopy = self
                intermediate = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                    try engineCopy.evaluatePrefixRule(split.prefix, in: content)
                }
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
                let engineCopy = self
                intermediate = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                    try engineCopy.evaluatePrefixRule(split.prefix, in: content)
                }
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
                    try engineCopy.evaluatePrefixRule(split.prefix, in: content)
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
                            intermediate = try engineCopy.evaluatePrefixRule(split.prefix, in: itemRaw, sharedSession: &sharedJSSession)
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
                            intermediate = try engineCopy.evaluatePrefixRule(split.prefix, in: item, sharedSession: &sharedJSSession)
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
}
