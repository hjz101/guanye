import Foundation

extension LegadoProvider {
    /// Shared audio/video pipeline, with browser work reserved for explicitly opted-in sources.
    func resolveMediaStream(for book: BookDescriptor, chapter: ChapterMeta, media: String) async throws -> ResolvedAudioStream {
        var finalURL = chapter.url
        var statusCode: Int?
        var extracted = ""
        let sourceBaseURL = source.bookSourceUrl
        func validatedStream(_ stream: ResolvedAudioStream) throws -> ResolvedAudioStream {
            guard let scheme = stream.url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  WebArticleImporter.isAllowedBookSourceURL(stream.url, sourceBaseURL: sourceBaseURL) else {
                throw BookProviderError.networkError("\(media)播放地址不安全，已拦截")
            }
            return stream
        }
        do {
            try Task.checkCancellation()
            guard !chapter.url.isEmpty else { throw BookProviderError.parseError("媒体章节链接为空") }
            let header = try await LegadoJSSandbox.resolveSourceHeaderJSONAsync(source: source, store: store, session: session)
            let baseHeaders = Self.decodeHeaderJSON(header)
            let rule = source.ruleContent
            let contentRule = rule?.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let wantsBrowser = rule?.webView == true || !(rule?.sourceRegex?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let (chapterURL, _) = LegadoNetwork.parseURLSpec(chapter.url)
            if contentRule.isEmpty,
               LegadoMediaMatcher.extract(from: chapterURL, baseURL: source.bookSourceUrl) != nil,
               let stream = Self.parseAudioStreamSpec(chapter.url, baseUrl: source.bookSourceUrl, fallbackHeaders: baseHeaders) {
                return try validatedStream(stream)
            }

            if contentRule.isEmpty,
               let mediaURL = await LegadoNetwork.probeMediaResponse(urlSpec: chapter.url, baseUrl: source.bookSourceUrl,
                                                                     sourceHeaderJSON: header, store: store, session: session,
                                                                     sourceKey: source.bookSourceUrl, enabledCookieJar: source.enabledCookieJar) {
                return try validatedStream(ResolvedAudioStream(url: mediaURL, headers: baseHeaders))
            }

            let response = try await LegadoNetwork.fetch(urlSpec: chapter.url, baseUrl: source.bookSourceUrl,
                                                        sourceHeaderJSON: header, store: store, session: session,
                                                        sourceKey: source.bookSourceUrl, enabledCookieJar: source.enabledCookieJar,
                                                        concurrentRate: source.concurrentRate)
            finalURL = response.finalURL
            statusCode = response.statusCode
            extracted = response.body
            let snapshot = LegadoJSBookSnapshot(id: book.id.uuidString, name: book.title, bookUrl: book.bookURL,
                                               tocUrl: book.tocURL, durChapterIndex: chapter.index, durChapterTitle: chapter.title)
            let engine = LegadoRuleEngine(config: LegadoJSContextConfig(source: source, baseUrl: finalURL, book: snapshot,
                                                                        chapterIndex: chapter.index, chapterTitle: chapter.title,
                                                                        chapterUrl: chapter.url, resolvedHeaderJSON: header,
                                                                        store: store, session: session))
            do {
                if !contentRule.isEmpty { extracted = try await engine.evaluateStringAsync(rule: contentRule, in: response.body) }
                if let replacement = rule?.replaceRegex, !replacement.isEmpty {
                    extracted = Self.applyReplaceRegex(replacement, using: engine, to: extracted)
                }
            } catch {
                try Task.checkCancellation()
                if error is CancellationError || !wantsBrowser { throw error }
                extracted = ""
            }
            let baseURL = URL(string: finalURL)?.host != nil ? finalURL : source.bookSourceUrl
            // Strip inline options only for validation, then retain their playback headers.
            let (outputURL, _) = LegadoNetwork.parseURLSpec(extracted)
            if let url = LegadoMediaMatcher.extract(from: outputURL, baseURL: baseURL, sourceRegex: rule?.sourceRegex,
                                                    isJavaScriptResult: !contentRule.isEmpty && !wantsBrowser),
               !["html", "htm"].contains(url.pathExtension.lowercased()) {
                let inline = Self.parseAudioStreamSpec(extracted, baseUrl: baseURL, fallbackHeaders: baseHeaders)
                return try validatedStream(ResolvedAudioStream(url: url, headers: inline?.headers ?? baseHeaders))
            }
            if let url = LegadoMediaMatcher.extract(from: finalURL, baseURL: baseURL) {
                return try validatedStream(ResolvedAudioStream(url: url, headers: baseHeaders))
            }
            if wantsBrowser {
                let request = try LegadoNetwork.mediaBrowserRequest(urlSpec: chapter.url, baseUrl: source.bookSourceUrl,
                                                                    sourceHeaderJSON: header, store: store,
                                                                    sourceKey: source.bookSourceUrl, enabledCookieJar: source.enabledCookieJar)
                let sniffer = await LegadoWebMediaSniffer()
                let url = try await sniffer.sniff(request: request, source: source, store: store)
                try Task.checkCancellation()
                var headers = baseHeaders
                if headers.keys.allSatisfy({ $0.caseInsensitiveCompare("Referer") != .orderedSame }) { headers["Referer"] = baseURL }
                return try validatedStream(ResolvedAudioStream(url: url, headers: headers))
            }
            throw BookProviderError.parseError("未能从书源解析出有效的\(media)播放地址")
        } catch {
            if error is CancellationError || Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            let line = LegadoMediaDiagnostic.line(media: media, sourceName: source.bookSourceName,
                                                  finalURL: finalURL, statusCode: statusCode, output: extracted)
            await LegadoUIBridge.shared.appendLog(line)
            throw error
        }
    }
}
