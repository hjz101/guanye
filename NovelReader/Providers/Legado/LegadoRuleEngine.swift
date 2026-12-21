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
        guard let trimmedRaw = rawRule?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedRaw.isEmpty else {
            return ""
        }

        if extractJSSection(from: trimmedRaw) != nil {
            let topAlternatives = splitTopLevelRuleCombinator(trimmedRaw, token: "||")
            if topAlternatives.count > 1 {
                for branch in topAlternatives {
                    let val = try evaluateString(rule: branch, in: content, isURL: isURL, parseJSResultAsJSON: parseJSResultAsJSON)
                    if !val.isEmpty { return val }
                }
                return ""
            }

            let topConcatenated = splitTopLevelRuleCombinator(trimmedRaw, token: "&&")
            if topConcatenated.count > 1 {
                let parts = try topConcatenated.map {
                    try evaluateString(rule: $0, in: content, isURL: false, parseJSResultAsJSON: parseJSResultAsJSON)
                }.filter { !$0.isEmpty }
                let joined = parts.joined(separator: "\n")
                return isURL ? resolveURL(joined) : joined
            }

            if let split = extractJSSection(from: trimmedRaw) {
                var intermediate = content
                if !split.prefix.isEmpty {
                    let cleanPrefix = expandGetDirectives(in: processPutDirectives(in: split.prefix, content: content))
                    if !cleanPrefix.isEmpty {
                        intermediate = try evaluatePrefixRule(cleanPrefix, in: content)
                    }
                }
                var jsOutput: String
                if split.script.isEmpty {
                    jsOutput = intermediate
                } else {
                    let effectiveScript = try expandJSONPathPlaceholdersInScript(split.script, content: content)
                    jsOutput = try LegadoJSSandbox.evaluateSync(
                        script: effectiveScript,
                        result: intermediate,
                        rawContent: content,
                        config: config,
                        parseResultAsJSON: parseJSResultAsJSON && split.prefix.isEmpty
                    )
                }
                if !split.innerRegexSuffix.isEmpty {
                    jsOutput = try evaluateRuleChainString(split.innerRegexSuffix, in: jsOutput)
                }
                let finalOutput: String
                if !split.suffix.isEmpty {
                    finalOutput = try evaluateString(rule: split.suffix, in: jsOutput, isURL: false)
                } else {
                    finalOutput = jsOutput
                }
                let trimmed = finalOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                return isURL ? resolveURL(trimmed) : trimmed
            }
        }

        let rawRule = expandGetDirectives(in: processPutDirectives(in: trimmedRaw, content: content))
        guard !rawRule.isEmpty else { return "" }

        let (baseWithoutOuterRegex, outerRegexSuffix) = splitRegexSuffixOutsideTemplates(rawRule)
        if !baseWithoutOuterRegex.isEmpty && !outerRegexSuffix.isEmpty,
           (baseWithoutOuterRegex.contains("{{")
            || splitTopLevel(baseWithoutOuterRegex, token: "||", stopAtRegex: true).count > 1
            || splitTopLevel(baseWithoutOuterRegex, token: "&&", stopAtRegex: true).count > 1) {
            var evaluated = try evaluateString(
                rule: baseWithoutOuterRegex,
                in: content,
                isURL: false,
                parseJSResultAsJSON: parseJSResultAsJSON
            )
            let expandedRegex = outerRegexSuffix.contains("{{")
                ? try expandTemplates(in: outerRegexSuffix, content: content, preserveNetworkPlaceholders: false)
                : outerRegexSuffix
            evaluated = try evaluateRuleChainString(expandedRegex, in: evaluated).trimmingCharacters(in: .whitespacesAndNewlines)
            return isURL ? resolveURL(evaluated) : evaluated
        }

        let alternatives = splitTopLevel(rawRule, token: "||", stopAtRegex: true)
        if alternatives.count > 1 {
            for branch in alternatives {
                let val = try evaluateString(rule: branch, in: content, isURL: isURL, parseJSResultAsJSON: parseJSResultAsJSON)
                if !val.isEmpty { return val }
            }
            return ""
        }

        let concatenated = splitTopLevel(rawRule, token: "&&", stopAtRegex: true)
        if concatenated.count > 1 {
            let parts = try concatenated.map {
                try evaluateString(rule: $0, in: content, isURL: false, parseJSResultAsJSON: parseJSResultAsJSON)
            }.filter { !$0.isEmpty }
            let joined = parts.joined(separator: "\n")
            return isURL ? resolveURL(joined) : joined
        }

        if rawRule.contains("{{") && rawRule.contains("}}") {
            let (templatePart, outerRegexSuffix) = splitRegexSuffixOutsideTemplates(rawRule)
            var expanded = try expandTemplates(in: templatePart, content: content, preserveNetworkPlaceholders: false)
            if !outerRegexSuffix.isEmpty {
                let expandedRegex = outerRegexSuffix.contains("{{")
                    ? try expandTemplates(in: outerRegexSuffix, content: content, preserveNetworkPlaceholders: false)
                    : outerRegexSuffix
                expanded = try evaluateRuleChainString(expandedRegex, in: expanded)
            }
            let trimmed = expanded.trimmingCharacters(in: .whitespacesAndNewlines)
            return isURL ? resolveURL(trimmed) : trimmed
        }

        let output = try evaluateRuleChainString(rawRule, in: content).trimmingCharacters(in: .whitespacesAndNewlines)
        return isURL ? resolveURL(output) : output
    }

    func evaluateList(rule rawRule: String?, in content: String) throws -> [String] {
        guard let trimmedRaw = rawRule?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedRaw.isEmpty else {
            return []
        }

        let topAlternatives = splitTopLevelRuleCombinator(trimmedRaw, token: "||")
        if topAlternatives.count > 1 {
            for branch in topAlternatives {
                let items = try evaluateList(rule: branch, in: content)
                if !items.isEmpty { return items }
            }
            return []
        }

        let topConcatenated = splitTopLevelRuleCombinator(trimmedRaw, token: "&&")
        if topConcatenated.count > 1 {
            var merged: [String] = []
            for branch in topConcatenated {
                merged.append(contentsOf: try evaluateList(rule: branch, in: content))
            }
            return merged
        }

        // Handle `<prefix><js>...</js><suffix>` and `<prefix>@js:...<##regex>` list rules
        if let split = extractJSSection(from: trimmedRaw) {
            var intermediate = content
            if !split.prefix.isEmpty {
                let cleanPrefix = expandGetDirectives(in: processPutDirectives(in: split.prefix, content: content))
                if !cleanPrefix.isEmpty {
                    intermediate = try evaluatePrefixRule(cleanPrefix, in: content)
                }
            }
            var jsOutput: String
            if split.script.isEmpty {
                jsOutput = intermediate
            } else {
                jsOutput = try LegadoJSSandbox.evaluateSync(
                    script: expandJSONPathPlaceholdersInScript(split.script, content: content),
                    result: intermediate,
                    rawContent: content,
                    config: config,
                    parseResultAsJSON: false
                )
            }
            if !split.innerRegexSuffix.isEmpty {
                jsOutput = try evaluateRuleChainString(split.innerRegexSuffix, in: jsOutput)
            }
            if !split.suffix.isEmpty {
                if split.suffix.hasPrefix("##") {
                    jsOutput = try evaluateRuleChainString(split.suffix, in: jsOutput)
                    return try decodeJSListOutput(jsOutput)
                }
                return try evaluateList(rule: split.suffix, in: jsOutput)
            }
            return try decodeJSListOutput(jsOutput)
        }

        let rawRule = expandGetDirectives(in: processPutDirectives(in: trimmedRaw, content: content))
        guard !rawRule.isEmpty else { return [] }
        return try evaluateStaticList(rule: rawRule, in: content)
    }

    // MARK: - Async API (runs JS off MainActor so `java.ajax` & `startBrowserAwait` never block UI)

    func evaluateStringAsync(rule rawRule: String?, in content: String, isURL: Bool = false, parseJSResultAsJSON: Bool = false) async throws -> String {
        guard let rawRule = rawRule?.trimmingCharacters(in: .whitespacesAndNewlines), !rawRule.isEmpty else {
            return ""
        }

        if extractJSSection(from: rawRule) != nil {
            let topAlternatives = splitTopLevelRuleCombinator(rawRule, token: "||")
            if topAlternatives.count > 1 {
                for branch in topAlternatives {
                    let val = try await evaluateStringAsync(rule: branch, in: content, isURL: isURL, parseJSResultAsJSON: parseJSResultAsJSON)
                    if !val.isEmpty { return val }
                }
                return ""
            }

            let topConcatenated = splitTopLevelRuleCombinator(rawRule, token: "&&")
            if topConcatenated.count > 1 {
                var parts: [String] = []
                for branch in topConcatenated {
                    let val = try await evaluateStringAsync(rule: branch, in: content, isURL: false, parseJSResultAsJSON: parseJSResultAsJSON)
                    if !val.isEmpty { parts.append(val) }
                }
                let joined = parts.joined(separator: "\n")
                return isURL ? resolveURL(joined) : joined
            }

            if let split = extractJSSection(from: rawRule) {
                let engineCopy = self
                let (intermediate, effectiveScript) = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                    var prefixOut = content
                    if !split.prefix.isEmpty {
                        let cleanPrefix = engineCopy.expandGetDirectives(in: engineCopy.processPutDirectives(in: split.prefix, content: content))
                        if !cleanPrefix.isEmpty {
                            prefixOut = try engineCopy.evaluatePrefixRule(cleanPrefix, in: content)
                        }
                    }
                    let scriptOut = split.script.isEmpty ? "" : try engineCopy.expandJSONPathPlaceholdersInScript(split.script, content: content)
                    return (prefixOut, scriptOut)
                }
                var jsOutput: String
                if effectiveScript.isEmpty {
                    jsOutput = intermediate
                } else {
                    jsOutput = try await LegadoJSSandbox.evaluateAsync(
                        script: effectiveScript,
                        result: intermediate,
                        rawContent: content,
                        config: config,
                        parseResultAsJSON: parseJSResultAsJSON && split.prefix.isEmpty
                    )
                }
                if !split.innerRegexSuffix.isEmpty {
                    let regexTail = split.innerRegexSuffix
                    let rawOut = jsOutput
                    jsOutput = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                        try engineCopy.evaluateRuleChainString(regexTail, in: rawOut)
                    }
                }
                let finalOutput: String
                if !split.suffix.isEmpty {
                    finalOutput = try await evaluateStringAsync(rule: split.suffix, in: jsOutput, isURL: false)
                } else {
                    finalOutput = jsOutput
                }
                let trimmed = finalOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                return isURL ? resolveURL(trimmed) : trimmed
            }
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
            let withGets = engine.expandGetDirectives(in: rawURL)
            return try engine.expandTemplates(in: withGets, content: "", preserveNetworkPlaceholders: true)
        }
    }

    func evaluateListAsync(rule rawRule: String?, in content: String) async throws -> [String] {
        guard let trimmedRaw = rawRule?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedRaw.isEmpty else {
            return []
        }

        let topAlternatives = splitTopLevelRuleCombinator(trimmedRaw, token: "||")
        if topAlternatives.count > 1 {
            for branch in topAlternatives {
                let items = try await evaluateListAsync(rule: branch, in: content)
                if !items.isEmpty { return items }
            }
            return []
        }

        let topConcatenated = splitTopLevelRuleCombinator(trimmedRaw, token: "&&")
        if topConcatenated.count > 1 {
            var merged: [String] = []
            for branch in topConcatenated {
                merged.append(contentsOf: try await evaluateListAsync(rule: branch, in: content))
            }
            return merged
        }

        if let split = extractJSSection(from: trimmedRaw) {
            let engineCopy = self
            let (intermediate, effectiveScript) = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                var prefixOut = content
                if !split.prefix.isEmpty {
                    let cleanPrefix = engineCopy.expandGetDirectives(in: engineCopy.processPutDirectives(in: split.prefix, content: content))
                    if !cleanPrefix.isEmpty {
                        prefixOut = try engineCopy.evaluatePrefixRule(cleanPrefix, in: content)
                    }
                }
                let scriptOut = split.script.isEmpty ? "" : try engineCopy.expandJSONPathPlaceholdersInScript(split.script, content: content)
                return (prefixOut, scriptOut)
            }
            var jsOutput: String
            if effectiveScript.isEmpty {
                jsOutput = intermediate
            } else {
                jsOutput = try await LegadoJSSandbox.evaluateAsync(
                    script: effectiveScript,
                    result: intermediate,
                    rawContent: content,
                    config: config,
                    parseResultAsJSON: false
                )
            }
            if !split.innerRegexSuffix.isEmpty {
                let regexTail = split.innerRegexSuffix
                let rawOut = jsOutput
                jsOutput = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                    try engineCopy.evaluateRuleChainString(regexTail, in: rawOut)
                }
            }
            if !split.suffix.isEmpty {
                if split.suffix.hasPrefix("##") {
                    let regexTail = split.suffix
                    let rawOut = jsOutput
                    jsOutput = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                        try engineCopy.evaluateRuleChainString(regexTail, in: rawOut)
                    }
                    return try decodeJSListOutput(jsOutput)
                }
                return try await evaluateListAsync(rule: split.suffix, in: jsOutput)
            }
            return try decodeJSListOutput(jsOutput)
        }

        let engineCopy = self
        return try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
            let rawRule = engineCopy.expandGetDirectives(in: engineCopy.processPutDirectives(in: trimmedRaw, content: content))
            guard !rawRule.isEmpty else { return [] }
            return try engineCopy.evaluateStaticList(rule: rawRule, in: content)
        }
    }

    /// High-throughput background chapter extraction avoiding per-chapter JSON re-serialization/re-parsing
    /// and MainActor hops (parses 3,000+ chapters in milliseconds instead of seconds).
    func extractChapterMetasAsync(
        listRule rawListRule: String?,
        nameRule rawNameRule: String?,
        urlRule rawURLRule: String?,
        isVolumeRule rawIsVolumeRule: String? = nil,
        in content: String,
        fallbackURL: String
    ) async throws -> [ChapterMeta] {
        guard let listRule = rawListRule?.trimmingCharacters(in: .whitespacesAndNewlines), !listRule.isEmpty else {
            return []
        }

        let cleanNameRule = rawNameRule?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanURLRule = rawURLRule?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanIsVolumeRule = rawIsVolumeRule?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let canUseFastJSONField = isSimpleStaticJSONFieldRule(cleanNameRule)
            && (cleanURLRule.isEmpty || isSimpleStaticJSONFieldRule(cleanURLRule))
            && (cleanIsVolumeRule.isEmpty || isSimpleStaticJSONFieldRule(cleanIsVolumeRule))

        // Step 1: Evaluate chapter list (JS or static) off MainActor
        let hasTopLevelListCombinator = splitTopLevelRuleCombinator(listRule, token: "||").count > 1
            || splitTopLevelRuleCombinator(listRule, token: "&&").count > 1
        if !hasTopLevelListCombinator, let split = extractJSSection(from: listRule) {
            let engineCopy = self
            let (intermediate, effectiveScript) = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                var prefixOut = content
                if !split.prefix.isEmpty {
                    let cleanPrefix = engineCopy.expandGetDirectives(in: engineCopy.processPutDirectives(in: split.prefix, content: content))
                    if !cleanPrefix.isEmpty {
                        prefixOut = try engineCopy.evaluatePrefixRule(cleanPrefix, in: content)
                    }
                }
                let scriptOut = split.script.isEmpty ? "" : try engineCopy.expandJSONPathPlaceholdersInScript(split.script, content: content)
                return (prefixOut, scriptOut)
            }
            var jsOutput: String
            if effectiveScript.isEmpty {
                jsOutput = intermediate
            } else {
                jsOutput = try await LegadoJSSandbox.evaluateAsync(
                    script: effectiveScript,
                    result: intermediate,
                    rawContent: content,
                    config: config,
                    parseResultAsJSON: false
                )
            }
            if !split.innerRegexSuffix.isEmpty {
                let regexTail = split.innerRegexSuffix
                let rawOut = jsOutput
                jsOutput = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                    try engineCopy.evaluateRuleChainString(regexTail, in: rawOut)
                }
            }
            var remainingSuffix = split.suffix
            if remainingSuffix.hasPrefix("##") {
                let regexTail = remainingSuffix
                let rawOut = jsOutput
                jsOutput = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                    try engineCopy.evaluateRuleChainString(regexTail, in: rawOut)
                }
                remainingSuffix = ""
            }

            // Fast path: JS returned a JSON array directly and name/url are simple JSON fields
            if remainingSuffix.isEmpty && canUseFastJSONField {
                let trimmed = jsOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("[") {
                    let engineCopy = self
                    return try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
                        engineCopy.extractChaptersFromJSONArrayString(
                            trimmed,
                            nameRule: cleanNameRule,
                            urlRule: cleanURLRule,
                            isVolumeRule: cleanIsVolumeRule,
                            fallbackURL: fallbackURL
                        )
                    }
                }
            }

            let items: [String]
            if !remainingSuffix.isEmpty {
                items = try await evaluateListAsync(rule: remainingSuffix, in: jsOutput)
            } else {
                items = try decodeJSListOutput(jsOutput)
            }
            return try await extractChaptersFromItemStrings(
                items,
                nameRule: cleanNameRule,
                urlRule: cleanURLRule,
                isVolumeRule: cleanIsVolumeRule,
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
                    isVolumeRule: cleanIsVolumeRule,
                    fallbackURL: fallbackURL
                )
            }
        }

        let items: [String] = try await LegadoJSSandbox.runAsync(timeout: config.executionTimeout) {
            let effectiveRule = engineCopy.expandGetDirectives(in: engineCopy.processPutDirectives(in: listRule, content: content))
            guard !effectiveRule.isEmpty else { return [] }
            return try engineCopy.evaluateStaticList(rule: effectiveRule, in: content)
        }

        return try await extractChaptersFromItemStrings(
            items,
            nameRule: cleanNameRule,
            urlRule: cleanURLRule,
            isVolumeRule: cleanIsVolumeRule,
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
                let hasTopCombinator = engineCopy.splitTopLevelRuleCombinator(trimmedRule, token: "||").count > 1
                    || engineCopy.splitTopLevelRuleCombinator(trimmedRule, token: "&&").count > 1
                if !hasTopCombinator, let split = engineCopy.extractJSSection(from: trimmedRule) {
                    var jsOutput: String
                    if split.script.isEmpty {
                        if split.prefix.isEmpty {
                            jsOutput = itemRaw
                        } else {
                            let cleanPrefix = engineCopy.expandGetDirectives(in: engineCopy.processPutDirectives(in: split.prefix, content: itemRaw))
                            jsOutput = cleanPrefix.isEmpty ? itemRaw : try engineCopy.evaluatePrefixRule(cleanPrefix, in: itemRaw, sharedSession: &sharedJSSession)
                        }
                    } else {
                        let session = try getSession()
                        if split.prefix.isEmpty, let parsedJSON {
                            jsOutput = try session.evaluate(script: expandJSONPathPlaceholdersInScript(split.script, content: itemRaw), jsonObject: parsedJSON)
                        } else {
                            var intermediate = itemRaw
                            if !split.prefix.isEmpty {
                                let cleanPrefix = engineCopy.expandGetDirectives(in: engineCopy.processPutDirectives(in: split.prefix, content: itemRaw))
                                if !cleanPrefix.isEmpty {
                                    intermediate = try engineCopy.evaluatePrefixRule(cleanPrefix, in: itemRaw, sharedSession: &sharedJSSession)
                                }
                            }
                            jsOutput = try session.evaluate(
                                script: expandJSONPathPlaceholdersInScript(split.script, content: itemRaw),
                                result: intermediate,
                                rawContent: itemRaw,
                                parseResultAsJSON: parsedJSON != nil && split.prefix.isEmpty
                            )
                        }
                    }
                    if !split.innerRegexSuffix.isEmpty {
                        jsOutput = try engineCopy.evaluateRuleChainString(split.innerRegexSuffix, in: jsOutput)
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
                let wordCount = try? evalField(rule.wordCount, itemRaw: itemRaw, parsedJSON: parsedJSON, isURL: false)
                let kind = try? evalField(rule.kind, itemRaw: itemRaw, parsedJSON: parsedJSON, isURL: false)
                let explicitAudioURL = LegadoProvider.isAudioBookURL(bookUrl)
                let explicitMangaURL = LegadoProvider.isMangaBookURL(bookUrl)
                let explicitVideoURL = LegadoProvider.isVideoBookURL(bookUrl)
                let looksLikeTextNovelChannel = Self.looksLikeNovelChannelItem(
                    latestChapter: latest,
                    intro: intro,
                    kind: kind,
                    bookURL: bookUrl
                )
                let isAudio = engineCopy.config.source?.isAudioSource == true
                    || explicitAudioURL
                    || (sourceInAudioMode && !looksLikeTextNovelChannel)
                let resolvedType: BookSourceType = {
                    if isAudio { return .legadoAudio }
                    if engineCopy.config.source?.isMangaSource == true
                        || explicitMangaURL
                        || (!looksLikeTextNovelChannel
                            && LegadoProvider.isSourceInMangaMode(sourceURL: sourceIdentifier, store: engineCopy.config.store)) {
                        return .legadoManga
                    }
                    if engineCopy.config.source?.isVideoSource == true
                        || explicitVideoURL
                        || (!looksLikeTextNovelChannel
                            && LegadoProvider.isSourceInVideoMode(sourceURL: sourceIdentifier, store: engineCopy.config.store)) {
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
                    sourceType: resolvedType,
                    wordCount: (wordCount?.isEmpty == false) ? wordCount : nil,
                    kind: (kind?.isEmpty == false) ? kind : nil
                ))
            }

            return results
        }
    }

    private func isSimpleStaticJSONFieldRule(_ rule: String) -> Bool {
        guard !rule.isEmpty else { return false }
        let lower = rule.lowercased()
        if lower.contains("<js>") || lower.contains("</js>") || lower.contains("@js:") || lower.contains("@put:") || lower.contains("@get:") {
            return false
        }
        let complexTokens = ["{{", "||", "&&", "##", "@@", "@css:", "css:", "@XPath:", "@xpath:", "xpath:", "/"]
        if complexTokens.contains(where: { rule.contains($0) }) { return false }
        return isJSONRule(rule) || isBareJSONKeyPath(rule)
    }

    private func extractChaptersFromJSONArrayString(
        _ jsonArrayString: String,
        nameRule: String,
        urlRule: String,
        isVolumeRule: String = "",
        fallbackURL: String
    ) -> [ChapterMeta] {
        guard let data = jsonArrayString.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return []
        }
        return extractChaptersFromJSONObjects(arr, nameRule: nameRule, urlRule: urlRule, isVolumeRule: isVolumeRule, fallbackURL: fallbackURL)
    }

    private static func isTruthyVolumeFlag(_ value: String) -> Bool {
        let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "true" || lower == "1"
    }

    private static func isJSONDictionaryVolume(_ dict: [String: Any]) -> Bool {
        if let b = dict["isVolume"] as? Bool, b { return true }
        if let b = dict["is_volume"] as? Bool, b { return true }
        if let s = dict["isVolume"] as? String, isTruthyVolumeFlag(s) { return true }
        if let s = dict["is_volume"] as? String, isTruthyVolumeFlag(s) { return true }
        return false
    }

    private func extractChaptersFromJSONObjects(
        _ objects: [Any],
        nameRule: String,
        urlRule: String,
        isVolumeRule: String = "",
        fallbackURL: String
    ) -> [ChapterMeta] {
        let namePath = stripPrefix(nameRule, prefixes: ["@json:", "json:"])
        let urlPath = stripPrefix(urlRule, prefixes: ["@json:", "json:"])
        let volPath = stripPrefix(isVolumeRule, prefixes: ["@json:", "json:"])
        let isSimpleNameKey = !namePath.contains(".") && !namePath.contains("[") && !namePath.hasPrefix("$")
        let isSimpleURLKey = !urlPath.isEmpty && !urlPath.contains(".") && !urlPath.contains("[") && !urlPath.hasPrefix("$")
        let isSimpleVolKey = !volPath.isEmpty && !volPath.contains(".") && !volPath.contains("[") && !volPath.hasPrefix("$")

        var chapters: [ChapterMeta] = []
        chapters.reserveCapacity(objects.count)

        for obj in objects {
            let dict = obj as? [String: Any]
            let name: String
            if isSimpleNameKey, let dict, let val = dict[namePath] {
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
            } else if isSimpleURLKey, let dict, let val = dict[urlPath] {
                rawURL = stringifyJSONValue(val).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                rawURL = resolveJSONPath(urlPath, in: obj)
                    .map { stringifyJSONValue($0) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }

            if rawURL.isEmpty && !urlPath.isEmpty {
                let isVolume: Bool = {
                    if isSimpleVolKey, let dict, let val = dict[volPath] {
                        return Self.isTruthyVolumeFlag(stringifyJSONValue(val))
                    }
                    if !volPath.isEmpty {
                        let v = resolveJSONPath(volPath, in: obj).map { stringifyJSONValue($0) }.joined()
                        if Self.isTruthyVolumeFlag(v) { return true }
                    }
                    if let dict, Self.isJSONDictionaryVolume(dict) { return true }
                    return false
                }()
                if isVolume { continue }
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
        isVolumeRule: String = "",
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

            let nameHasCombinator = engineCopy.splitTopLevelRuleCombinator(nameRule, token: "||").count > 1
                || engineCopy.splitTopLevelRuleCombinator(nameRule, token: "&&").count > 1
            let urlHasCombinator = engineCopy.splitTopLevelRuleCombinator(urlRule, token: "||").count > 1
                || engineCopy.splitTopLevelRuleCombinator(urlRule, token: "&&").count > 1
            let volHasCombinator = engineCopy.splitTopLevelRuleCombinator(isVolumeRule, token: "||").count > 1
                || engineCopy.splitTopLevelRuleCombinator(isVolumeRule, token: "&&").count > 1
            let nameJS = nameHasCombinator ? nil : engineCopy.extractJSSection(from: nameRule)
            let urlJS = urlHasCombinator ? nil : engineCopy.extractJSSection(from: urlRule)
            let volJS = (isVolumeRule.isEmpty || volHasCombinator) ? nil : engineCopy.extractJSSection(from: isVolumeRule)
            let isSimpleName = engineCopy.isSimpleStaticJSONFieldRule(nameRule)
            let isSimpleURL = !urlRule.isEmpty && engineCopy.isSimpleStaticJSONFieldRule(urlRule)
            let isSimpleVol = !isVolumeRule.isEmpty && engineCopy.isSimpleStaticJSONFieldRule(isVolumeRule)
            let namePath = engineCopy.stripPrefix(nameRule, prefixes: ["@json:", "json:"])
            let urlPath = engineCopy.stripPrefix(urlRule, prefixes: ["@json:", "json:"])
            let volPath = engineCopy.stripPrefix(isVolumeRule, prefixes: ["@json:", "json:"])

            func extractSimpleJSONField(_ jsonPath: String, from parsedJSON: Any) -> String {
                if !jsonPath.contains(".") && !jsonPath.contains("[") && !jsonPath.hasPrefix("$"),
                   let dict = parsedJSON as? [String: Any],
                   let direct = dict[jsonPath] {
                    return engineCopy.stringifyJSONValue(direct).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return engineCopy.resolveJSONPath(jsonPath, in: parsedJSON)
                    .map { engineCopy.stringifyJSONValue($0) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }

            func evalFast(_ rawRule: String, jsSplit: JSSectionSplit?, isSimpleJSON: Bool, jsonPath: String, item: String, parsedJSON: Any?, isURL: Bool) throws -> String {
                if rawRule.isEmpty { return "" }
                if let parsedJSON, isSimpleJSON {
                    let val = extractSimpleJSONField(jsonPath, from: parsedJSON)
                    return isURL ? engineCopy.resolveURL(val) : val
                }
                if let split = jsSplit {
                    var jsOut: String
                    if split.script.isEmpty {
                        if split.prefix.isEmpty {
                            jsOut = item
                        } else if let parsedJSON, engineCopy.isSimpleStaticJSONFieldRule(split.prefix) {
                            let prefixPath = engineCopy.stripPrefix(split.prefix, prefixes: ["@json:", "json:"])
                            jsOut = extractSimpleJSONField(prefixPath, from: parsedJSON)
                        } else {
                            let cleanPrefix = engineCopy.expandGetDirectives(in: engineCopy.processPutDirectives(in: split.prefix, content: item))
                            jsOut = cleanPrefix.isEmpty ? item : try engineCopy.evaluatePrefixRule(cleanPrefix, in: item, sharedSession: &sharedJSSession)
                        }
                    } else {
                        let session = try getSession()
                        if split.prefix.isEmpty, let parsedJSON {
                            jsOut = try session.evaluate(script: expandJSONPathPlaceholdersInScript(split.script, content: item), jsonObject: parsedJSON)
                        } else {
                            var intermediate = item
                            if !split.prefix.isEmpty {
                                if let parsedJSON, engineCopy.isSimpleStaticJSONFieldRule(split.prefix) {
                                    let prefixPath = engineCopy.stripPrefix(split.prefix, prefixes: ["@json:", "json:"])
                                    intermediate = extractSimpleJSONField(prefixPath, from: parsedJSON)
                                } else {
                                    let cleanPrefix = engineCopy.expandGetDirectives(in: engineCopy.processPutDirectives(in: split.prefix, content: item))
                                    if !cleanPrefix.isEmpty {
                                        intermediate = try engineCopy.evaluatePrefixRule(cleanPrefix, in: item, sharedSession: &sharedJSSession)
                                    }
                                }
                            }
                            jsOut = try session.evaluate(
                                script: expandJSONPathPlaceholdersInScript(split.script, content: item),
                                result: intermediate,
                                rawContent: item,
                                parseResultAsJSON: parsedJSON != nil && split.prefix.isEmpty
                            )
                        }
                    }
                    if !split.innerRegexSuffix.isEmpty {
                        jsOut = try engineCopy.evaluateRuleChainString(split.innerRegexSuffix, in: jsOut)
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
                sharedJSSession?.setChapterIndex(chapters.count)
                let trimmedItem = item.trimmingCharacters(in: .whitespacesAndNewlines)
                let parsedJSON: Any? = (trimmedItem.hasPrefix("{") || trimmedItem.hasPrefix("["))
                    ? trimmedItem.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) }
                    : nil

                let name = try evalFast(nameRule, jsSplit: nameJS, isSimpleJSON: isSimpleName, jsonPath: namePath, item: item, parsedJSON: parsedJSON, isURL: false)
                guard !name.isEmpty else { continue }
                let url = try evalFast(urlRule, jsSplit: urlJS, isSimpleJSON: isSimpleURL, jsonPath: urlPath, item: item, parsedJSON: parsedJSON, isURL: true)

                // Skip volume separator entries whose JS/rule intentionally returned an empty chapter URL
                if url.isEmpty && !urlRule.isEmpty {
                    var isVol = false
                    if !isVolumeRule.isEmpty {
                        let volRaw = (try? evalFast(isVolumeRule, jsSplit: volJS, isSimpleJSON: isSimpleVol, jsonPath: volPath, item: item, parsedJSON: parsedJSON, isURL: false)) ?? ""
                        isVol = Self.isTruthyVolumeFlag(volRaw)
                    }
                    if !isVol, let dict = parsedJSON as? [String: Any] {
                        isVol = Self.isJSONDictionaryVolume(dict)
                    }
                    if isVol {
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
        let (urlPart, optionSuffix) = Self.splitURLAndRawOption(trimmed)
        guard !urlPart.isEmpty,
              let base = URL(string: baseUrl),
              base.scheme?.lowercased() == "http" || base.scheme?.lowercased() == "https",
              let resolved = URL(string: urlPart, relativeTo: base)?.absoluteString else {
            return trimmed
        }
        return resolved + optionSuffix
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
            let cssRule = stripPrefix(rule, prefixes: ["@@", "@css:", "css:"])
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

    /// Detects novel-only channel records emitted by novel aggregators (e.g. `大灰狼聚合` returning
    /// 番茄 / 百度 / 七猫 / 起点 prose novels) so multi-mode fallback flags never misclassify them as comics/videos.
    static func looksLikeNovelChannelItem(
        latestChapter: String?,
        intro: String?,
        kind: String?,
        bookURL: String
    ) -> Bool {
        if LegadoProvider.isMangaBookURL(bookURL)
            || LegadoProvider.isVideoBookURL(bookURL)
            || LegadoProvider.isAudioBookURL(bookURL) {
            return false
        }
        let kindLower = (kind ?? "").lowercased()
        let nonNovelKindMarkers = ["漫画", "漫剧", "短剧", "视频", "影视", "有声", "听书", "manga", "comic", "video", "drama", "audio"]
        if nonNovelKindMarkers.contains(where: { kindLower.contains($0) }) {
            return false
        }
        let latestClean = (latestChapter ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let novelChannelPrefixes = [
            "番茄", "百度", "七猫", "起点", "晋江", "笔趣阁", "纵横", "刺猬猫", "飞卢",
            "阅文", "书旗", "得间", "米读", "免费小说", "svip_"
        ]
        if !latestClean.isEmpty && novelChannelPrefixes.contains(where: { latestClean == $0 || latestClean.hasPrefix($0) }) {
            return true
        }
        let introClean = (intro ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if introClean.hasPrefix("第一章") || introClean.hasPrefix("第1章")
            || introClean.hasPrefix("楔子") || introClean.hasPrefix("序章") {
            return true
        }
        return false
    }
}
