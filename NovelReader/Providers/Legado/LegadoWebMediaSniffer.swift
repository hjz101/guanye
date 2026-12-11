import Foundation
import WebKit

/// One bounded browser per resolution. Its cookie store, handlers and tasks die together.
@MainActor
final class LegadoWebMediaSniffer: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<URL, Error>?
    private var pollingTask: Task<Void, Never>?
    private var baseURL = ""
    private var regex: String?
    private var webJS: String?
    private var privacyGeneration: UInt64 = 0
    private var completed = false

    func sniff(request: URLRequest, source: LegadoBookSource, store: LegadoRuntimeStore,
               timeout: TimeInterval = 15) async throws -> URL {
        try Task.checkCancellation()
        guard !OfflineDownloadManager.shared.isPrivacyLocked else { throw CancellationError() }
        privacyGeneration = OfflineDownloadManager.shared.privacyGeneration
        baseURL = request.url?.absoluteString ?? source.bookSourceUrl
        regex = source.ruleContent?.sourceRegex
        webJS = source.ruleContent?.webJs
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.allowsInlineMediaPlayback = true
        configuration.userContentController.add(self, name: "legadoMedia")
        configuration.userContentController.addUserScript(WKUserScript(source: Self.observerScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.customUserAgent = request.value(forHTTPHeaderField: "User-Agent") ?? LegadoNetwork.defaultUserAgent
        view.navigationDelegate = self
        webView = view
        let deadline = ProcessInfo.processInfo.systemUptime + max(0, min(timeout, 15))
        return try await withTaskCancellationHandler {
            do {
                if source.enabledCookieJar {
                    for cookie in store.allCookies(sourceKey: source.bookSourceUrl) {
                        try checkPrivacy()
                        await configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
                    }
                }
                try checkPrivacy()
                try Task.checkCancellation()
                return try await withCheckedThrowingContinuation { continuation in
                    self.continuation = continuation
                    view.load(request)
                    pollingTask = Task { [weak self] in
                        while let self, !Task.isCancelled, !self.completed {
                            do {
                                try self.checkPrivacy()
                                if ProcessInfo.processInfo.systemUptime >= deadline {
                                    throw BookProviderError.parseError("网页媒体嗅探超时")
                                }
                                self.inspectPage()
                                try await Task.sleep(for: .milliseconds(200))
                            } catch {
                                self.finish(.failure(error))
                                return
                            }
                        }
                    }
                }
            } catch {
                finish(.failure(error))
                throw error
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(.failure(CancellationError())) }
        }
    }

    private func checkPrivacy() throws {
        guard !completed, !OfflineDownloadManager.shared.isPrivacyLocked,
              OfflineDownloadManager.shared.privacyGeneration == privacyGeneration else { throw CancellationError() }
    }

    private func consider(_ raw: String, isJavaScriptResult: Bool = false) {
        guard (try? checkPrivacy()) != nil,
              let url = LegadoMediaMatcher.extract(from: raw, baseURL: webView?.url?.absoluteString ?? baseURL,
                                                  sourceRegex: regex, isJavaScriptResult: isJavaScriptResult) else { return }
        finish(.success(url))
    }

    private var evaluatingWebJS = false
    private func inspectPage() {
        guard let view = webView, !evaluatingWebJS else { return }
        view.evaluateJavaScript("window.__legadoScan && window.__legadoScan()", completionHandler: nil)
        if let webJS, !webJS.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            evaluatingWebJS = true
            view.evaluateJavaScript(webJS) { [weak self] value, _ in
                guard let self else { return }
                self.evaluatingWebJS = false
                if let text = value as? String { self.consider(text, isJavaScriptResult: true) }
                else if let value, JSONSerialization.isValidJSONObject(value),
                        let data = try? JSONSerialization.data(withJSONObject: value),
                        let text = String(data: data, encoding: .utf8) { self.consider(text) }
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if let text = message.body as? String { consider(text) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard (try? checkPrivacy()) != nil else { decisionHandler(.cancel); finish(.failure(CancellationError())); return }
        if let url = navigationAction.request.url {
            consider(url.absoluteString)
            guard ["http", "https", "about"].contains(url.scheme?.lowercased() ?? "") else { decisionHandler(.cancel); return }
        }
        decisionHandler(completed ? .cancel : .allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        guard (try? checkPrivacy()) != nil else { decisionHandler(.cancel); finish(.failure(CancellationError())); return }
        if let url = navigationResponse.response.url { consider(url.absoluteString) }
        decisionHandler(completed ? .cancel : .allow)
    }

    private static func isIgnorableWebNavigationError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return true
        }
        // WebKit 102 = Frame load interrupted (e.g. cancelled custom app-scheme redirect);
        // WebKit 204 = Plug-in handled load (direct media stream response).
        if nsError.domain == "WebKitErrorDomain" && (nsError.code == 102 || nsError.code == 204) {
            return true
        }
        return false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { inspectPage() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard !Self.isIgnorableWebNavigationError(error) else { return }
        finish(.failure(BookProviderError.networkError("网页媒体加载失败")))
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard !Self.isIgnorableWebNavigationError(error) else { return }
        finish(.failure(BookProviderError.networkError("网页媒体加载失败")))
    }

    private func finish(_ result: Result<URL, Error>) {
        guard !completed else { return }
        completed = true
        pollingTask?.cancel()
        pollingTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "legadoMedia")
        webView = nil
        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume(with: result)
    }

    private static let observerScript = #"""
    (() => {
      const seen = new Set();
      const report = value => {
        if (typeof value !== 'string' || seen.has(value) || seen.size > 4096) return;
        seen.add(value); window.webkit.messageHandlers.legadoMedia.postMessage(value);
      };
      try { new PerformanceObserver(list => list.getEntries().forEach(e => report(e.name))).observe({entryTypes:['resource']}); } catch (_) {}
      const fetch = window.fetch;
      window.fetch = function(input, ...args) { report(typeof input === 'string' ? input : input.url); return fetch.call(this, input, ...args); };
      const open = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function(method, url, ...args) { report(String(url)); return open.call(this, method, url, ...args); };
      window.__legadoScan = () => {
        performance.getEntriesByType('resource').forEach(e => report(e.name));
        document.querySelectorAll('audio,video,source').forEach(e => { report(e.currentSrc); report(e.src); });
      };
      document.addEventListener('DOMContentLoaded', window.__legadoScan);
    })();
    """#
}
