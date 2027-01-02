import CryptoKit
import SwiftData
import SwiftUI
import WebKit

/// Built-in WKWebView modal triggered by Legado 3.0 `java.startBrowser` / `java.startBrowserAwait` / `java.showBrowser`.
/// Synchronizes cookies bidirectionally with `LegadoRuntimeStore` so authenticated sessions & verifications carry over.
struct LegadoWebViewSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager: ThemeManager?
    let request: LegadoBrowserRequest
    let onFinish: (LegadoBrowserResult) -> Void

    @State private var currentURL: String = ""
    @State private var isLoading = true
    @State private var webViewRef: WKWebView?
    @State private var didConfirmDone = false
    @State private var didFinish = false
    @State private var pendingImportTarget: LegadoBrowserRequest.LegadoImportTarget?
    @State private var isImportingBookSource = false
    @State private var importResultTitle: String?
    @State private var importResultMessage: String?

    private var palette: AppSkinPalette {
        (themeManager ?? .shared).resolvedPalette(colorScheme: colorScheme)
    }

    private var isInteractiveHTMLModal: Bool {
        !(request.htmlContent?.isEmpty ?? true)
    }

    var body: some View {
        NavigationStack {
            LegadoWebViewRepresentable(
                request: request,
                currentURL: $currentURL,
                isLoading: $isLoading,
                webViewRef: $webViewRef,
                onLegadoImport: { target in
                    guard !isImportingBookSource else { return }
                    pendingImportTarget = target
                }
            )
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if isInteractiveHTMLModal {
                        Button("取消") {
                            Task { await dismissCancelled() }
                        }
                    } else {
                        HStack(spacing: 14) {
                            Button {
                                webViewRef?.goBack()
                            } label: {
                                Image(systemName: "chevron.left")
                            }
                            Button {
                                webViewRef?.reload()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        didConfirmDone = true
                        Task { await syncCookiesAndDismiss() }
                    }
                    .fontWeight(.semibold)
                }
            }
            .overlay(alignment: .top) {
                if isLoading || isImportingBookSource {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(palette.accent)
                }
            }
            .overlay {
                if isImportingBookSource {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(palette.accent)
                        Text("正在下载并更新书源...")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .alert(
                "导入或更新书源",
                isPresented: Binding(
                    get: { pendingImportTarget != nil },
                    set: { if !$0 { pendingImportTarget = nil } }
                ),
                presenting: pendingImportTarget
            ) { target in
                Button("取消", role: .cancel) {
                    pendingImportTarget = nil
                }
                Button("导入并更新") {
                    pendingImportTarget = nil
                    Task { await performLegadoImport(target) }
                }
            } message: { target in
                Text("将从以下来源导入并更新本地书源（已存在书源保留当前启用状态）：\n\(target.displaySummary)")
            }
            .alert(
                importResultTitle ?? "书源导入",
                isPresented: Binding(
                    get: { importResultMessage != nil },
                    set: { if !$0 { importResultMessage = nil } }
                )
            ) {
                Button("确定", role: .cancel) {
                    importResultMessage = nil
                }
            } message: {
                Text(importResultMessage ?? "")
            }
        }
        .interactiveDismissDisabled(false)
        .onDisappear {
            // Only an explicit tap on "完成" may evaluate `outerHTML` or persist cookies;
            // swipe-down or cancellation completes pending waiters cleanly with an empty body.
            if !didConfirmDone {
                Task { await dismissCancelled() }
            }
        }
    }

    @MainActor
    private func dismissCancelled() async {
        guard !didFinish else { return }
        didFinish = true
        guard LegadoUIBridge.shared.isBrowserRequestActive(request.id) else { return }
        webViewRef = nil
        onFinish(LegadoBrowserResult(url: request.url, body: ""))
    }

    @MainActor
    private func syncCookiesAndDismiss() async {
        guard !didFinish else { return }
        didFinish = true
        guard let webView = webViewRef else {
            onFinish(LegadoBrowserResult(url: currentURL.isEmpty ? request.url : currentURL, body: ""))
            return
        }

        let finalURL = webView.url?.absoluteString ?? (currentURL.isEmpty ? request.url : currentURL)

        if request.sourceKey != nil && !isInteractiveHTMLModal {
            let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            if !cookies.isEmpty || (webView.url != nil && LegadoUIBridge.shared.isBrowserRequestActive(request.id)) {
                request.persistBrowserCookies(cookies)
            }
        }

        let html = (try? await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String) ?? ""
        guard LegadoUIBridge.shared.isBrowserRequestActive(request.id) else { return }
        webViewRef = nil
        onFinish(LegadoBrowserResult(url: finalURL, body: html))
    }

    @MainActor
    private func performLegadoImport(_ target: LegadoBrowserRequest.LegadoImportTarget) async {
        guard !isImportingBookSource else { return }
        isImportingBookSource = true
        defer { isImportingBookSource = false }

        do {
            let data: Data
            switch target {
            case .remoteURL(let url):
                guard WebArticleImporter.isSafePublicURL(url) else {
                    throw BookProviderError.parseError("出于安全考虑，禁止从本地或私网地址在线导入书源")
                }
                var urlRequest = URLRequest(url: url, timeoutInterval: 25)
                urlRequest.setValue(LegadoNetwork.defaultUserAgent, forHTTPHeaderField: "User-Agent")
                let maxImportBytes = 10 * 1024 * 1024
                let redirectDelegate = WebArticleImporter.SafeRedirectDelegate()
                let (bytes, response) = try await URLSession.shared.bytes(for: urlRequest, delegate: redirectDelegate)
                if redirectDelegate.didBlockRedirect {
                    throw BookProviderError.parseError("书源地址重定向至不安全的本地或私网目标")
                }
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw BookProviderError.parseError("服务器返回状态码 \(http.statusCode)")
                }
                if let finalURL = response.url, !WebArticleImporter.isSafePublicURL(finalURL) {
                    throw BookProviderError.parseError("书源地址重定向至不安全的本地或私网目标")
                }
                var downloaded = Data()
                for try await chunk in bytes {
                    downloaded.append(chunk)
                    if downloaded.count > maxImportBytes {
                        throw BookProviderError.parseError("书源文件超过 10 MB 限制")
                    }
                }
                data = downloaded
            case .inlineJSON(let raw):
                data = Data(raw.utf8)
            }

            let summary = try LegadoBrowserRequest.importLegadoBookSources(from: data, into: modelContext)
            importResultTitle = "书源更新完成"
            importResultMessage = summary.message
            LegadoUIBridge.shared.showToast(summary.message, long: false)
        } catch {
            importResultTitle = "书源更新失败"
            importResultMessage = error.localizedDescription
            LegadoUIBridge.shared.showToast("书源更新失败：\(error.localizedDescription)", long: true)
        }
    }
}

private struct LegadoWebViewRepresentable: UIViewRepresentable {
    let request: LegadoBrowserRequest
    @Binding var currentURL: String
    @Binding var isLoading: Bool
    @Binding var webViewRef: WKWebView?
    let onLegadoImport: @MainActor (LegadoBrowserRequest.LegadoImportTarget) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(request: request, currentURL: $currentURL, isLoading: $isLoading, onLegadoImport: onLegadoImport)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = request.makeWebConfiguration()
        let isHTMLModal = !(request.htmlContent?.isEmpty ?? true)
        if isHTMLModal {
            config.userContentController.addUserScript(
                WKUserScript(
                    source: OfflineHTMLSandbox.disableWebRTCScript,
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: false
                )
            )
        }
        let webView = WKWebView(frame: .zero, configuration: config)
        let parsed = LegadoBrowserRequest.parseURLSpec(request.url)
        webView.customUserAgent = parsed.customUserAgent ?? LegadoNetwork.defaultUserAgent
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        if !isHTMLModal {
            config.websiteDataStore.httpCookieStore.add(context.coordinator)
        }

        DispatchQueue.main.async {
            self.webViewRef = webView
        }

        Task { @MainActor in
            if !isHTMLModal {
                await request.seedCookies(in: config.websiteDataStore.httpCookieStore)
                context.coordinator.isSeeded = true
            }
            guard LegadoUIBridge.shared.isBrowserRequestActive(request.id) else { return }
            if let html = request.htmlContent, !html.isEmpty {
                // Always use an opaque null origin (`baseURL: nil`) so inline HTML never inherits an arbitrary origin.
                webView.loadHTMLString(html, baseURL: nil)
            } else if let url = parsed.url,
                      request.isAllowedNavigationURL(url) {
                var urlRequest = URLRequest(url: url)
                for (key, value) in parsed.headers {
                    urlRequest.setValue(value, forHTTPHeaderField: key)
                }
                webView.load(urlRequest)
            } else {
                isLoading = false
            }
        }

        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
        let request: LegadoBrowserRequest
        @Binding var currentURL: String
        @Binding var isLoading: Bool
        let onLegadoImport: @MainActor (LegadoBrowserRequest.LegadoImportTarget) -> Void
        var isSeeded = false

        init(
            request: LegadoBrowserRequest,
            currentURL: Binding<String>,
            isLoading: Binding<Bool>,
            onLegadoImport: @escaping @MainActor (LegadoBrowserRequest.LegadoImportTarget) -> Void
        ) {
            self.request = request
            _currentURL = currentURL
            _isLoading = isLoading
            self.onLegadoImport = onLegadoImport
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            if let url = navigationAction.request.url,
               let target = LegadoBrowserRequest.parseLegadoImportURL(url) {
                onLegadoImport(target)
                decisionHandler(.cancel)
                return
            }
            let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
            if scheme == "about" {
                decisionHandler(.allow)
            } else if (scheme == "http" || scheme == "https"),
                      let navURL = navigationAction.request.url,
                      request.isAllowedNavigationURL(navURL) {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            guard isSeeded, let sourceKey = request.sourceKey else { return }
            let store = request.store
            Task { @MainActor in
                let cookies = await cookieStore.allCookies()
                guard !cookies.isEmpty else { return }
                store.mergeBrowserCookies(cookies, sourceKey: sourceKey)
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
            currentURL = webView.url?.absoluteString ?? ""
            guard isSeeded, let sourceKey = request.sourceKey else { return }
            let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
            let store = request.store
            Task { @MainActor in
                let cookies = await cookieStore.allCookies()
                guard !cookies.isEmpty else { return }
                store.mergeBrowserCookies(cookies, sourceKey: sourceKey)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = navigationAction.request.url,
               let target = LegadoBrowserRequest.parseLegadoImportURL(url) {
                Task { @MainActor in onLegadoImport(target) }
                return nil
            }
            if navigationAction.targetFrame == nil || !(navigationAction.targetFrame?.isMainFrame ?? true) {
                if let url = navigationAction.request.url, request.isAllowedNavigationURL(url) {
                    webView.load(navigationAction.request)
                }
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping @MainActor () -> Void
        ) {
            LegadoUIBridge.shared.showToast(message, long: false, sourceKey: request.sourceKey)
            completionHandler()
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping @MainActor (Bool) -> Void
        ) {
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
                  var presenter = scene.windows.first(where: \.isKeyWindow)?.rootViewController else {
                completionHandler(false)
                return
            }
            while let presented = presenter.presentedViewController {
                presenter = presented
            }
            let alert = UIAlertController(title: "网页确认", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
            presenter.present(alert, animated: true)
        }
    }
}

extension LegadoBrowserRequest {
    func isAllowedNavigationURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https") else {
            return false
        }
        return WebArticleImporter.isAllowedBookSourceURL(url, sourceBaseURL: sourceKey)
    }

    static func parseURLSpec(_ raw: String) -> (url: URL?, headers: [String: String], customUserAgent: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, [:], nil) }
        var urlPart = trimmed
        var headers: [String: String] = [:]

        if let commaRange = trimmed.range(of: ",{") {
            let candidateURL = String(trimmed[..<commaRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let jsonPart = String(trimmed[trimmed.index(after: commaRange.lowerBound)...])
            if let data = jsonPart.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                urlPart = candidateURL
                if let rawHeaders = obj["headers"] as? [String: Any] {
                    for (k, v) in rawHeaders {
                        headers[k] = String(describing: v)
                    }
                } else if let headerStr = obj["headers"] as? String,
                          let hData = headerStr.data(using: .utf8),
                          let parsedH = try? JSONSerialization.jsonObject(with: hData) as? [String: Any] {
                    for (k, v) in parsedH {
                        headers[k] = String(describing: v)
                    }
                }
            }
        }

        let customUA = headers.first { $0.key.caseInsensitiveCompare("User-Agent") == .orderedSame }?.value
        let url = URL(string: urlPart)
            ?? urlPart.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
        return (url, headers, customUA)
    }

    func persistBrowserCookies(_ cookies: [HTTPCookie]) {
        guard let sourceKey, (htmlContent?.isEmpty ?? true) else { return }
        if enabledCookieJar {
            store.synchronizeBrowserCookies(cookies, sourceKey: sourceKey)
        } else {
            store.mergeBrowserCookies(cookies, sourceKey: sourceKey)
        }
    }

    /// Deterministic UUID per `sourceKey` for an isolated persistent `WKWebsiteDataStore(forIdentifier:)`.
    /// Keeps cookies, `localStorage`, and `IndexedDB` logged-in across browser reopenings while strictly
    /// isolating different book sources from each other and from `WKWebsiteDataStore.default()`.
    static func websiteDataStoreIdentifier(for sourceKey: String) -> UUID {
        let normalized = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digest = Array(SHA256.hash(data: Data("guanye.legado.webview.v1:\(normalized)".utf8)))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50 // version 5 style
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // RFC 4122 variant
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    private static let createdDataStoreIDsKey = "legado.webview.createdDataStoreIDs.v1"

    @MainActor
    private static func recordCreatedDataStoreIdentifier(_ id: UUID) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: createdDataStoreIDsKey) ?? [])
        if ids.insert(id.uuidString).inserted {
            UserDefaults.standard.set(Array(ids), forKey: createdDataStoreIDsKey)
        }
    }

    @MainActor
    static func removePersistentWebData(for sourceKey: String) async {
        let trimmed = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let id = websiteDataStoreIdentifier(for: trimmed)
        // Skip WebKit store removal when no persistent store was ever created for this source;
        // avoids unnecessary WebKit XPC startup and an iOS 26.5 Simulator crash when removing
        // uncreated identifiers before WebKit's RunLoop is initialized.
        var ids = Set(UserDefaults.standard.stringArray(forKey: createdDataStoreIDsKey) ?? [])
        guard ids.remove(id.uuidString) != nil else { return }
        UserDefaults.standard.set(Array(ids), forKey: createdDataStoreIDsKey)
        try? await WKWebsiteDataStore.remove(forIdentifier: id)
    }

    @MainActor
    func makeWebConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        // Use a source-isolated persistent store for interactive web logins (keeps localStorage/JWT/cookies
        // across reopenings without leaking between sources); transient HTML modals & ephemeral test stores
        // stay non-persistent.
        if let key = sourceKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !key.isEmpty,
           (htmlContent?.isEmpty ?? true),
           store === LegadoRuntimeStore.shared {
            let id = Self.websiteDataStoreIdentifier(for: key)
            Self.recordCreatedDataStoreIdentifier(id)
            configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: id)
        } else {
            configuration.websiteDataStore = .nonPersistent()
        }
        return configuration
    }

    @MainActor
    func seedCookies(in cookieStore: WKHTTPCookieStore) async {
        guard let sourceKey else { return }
        for cookie in store.allCookies(sourceKey: sourceKey) { await cookieStore.setCookie(cookie) }
    }

    enum LegadoImportTarget: Equatable, Sendable {
        case remoteURL(URL)
        case inlineJSON(String)

        var displaySummary: String {
            switch self {
            case .remoteURL(let url):
                return url.absoluteString
            case .inlineJSON:
                return "内联书源 JSON"
            }
        }
    }

    struct LegadoBookSourceImportSummary: Equatable, Sendable {
        let inserted: Int
        let updated: Int
        let sourceNames: [String]

        var message: String {
            let preview = sourceNames.prefix(3).joined(separator: "、")
            let suffix = preview.isEmpty ? "" : "（\(preview)\(sourceNames.count > 3 ? " 等" : "")）"
            return "新增 \(inserted) 条，更新 \(updated) 条\(suffix)"
        }
    }

    /// Parses `legado://import/bookSource?src=...` (and `yuedu://` / `importonline` aliases).
    /// Only accepts `http`/`https` remote URLs or inline JSON payloads.
    static func parseLegadoImportURL(_ url: URL) -> LegadoImportTarget? {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "legado" || scheme == "yuedu",
              url.host?.lowercased() == "import" else {
            return nil
        }
        let action = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard action == "booksource" || action == "importonline" else {
            return nil
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let rawSrc = components.queryItems?.first(where: { $0.name.lowercased() == "src" })?.value else {
            return nil
        }
        let trimmed = rawSrc.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            return .inlineJSON(trimmed)
        }
        guard let remoteURL = URL(string: trimmed)
                ?? trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:)),
              let remoteScheme = remoteURL.scheme?.lowercased(),
              remoteScheme == "http" || remoteScheme == "https",
              let host = remoteURL.host, !host.isEmpty else {
            return nil
        }
        return .remoteURL(remoteURL)
    }

    @MainActor
    static func importLegadoBookSources(from data: Data, into modelContext: ModelContext) throws -> LegadoBookSourceImportSummary {
        let normalized = AppFileImport.normalizedJSONData(from: data)
        let decoded = try LegadoBookSource.decodeSources(from: normalized)
        let existing = try modelContext.fetch(FetchDescriptor<BookSourceRecord>())
        var recordsByURL = Dictionary(existing.map { ($0.sourceURL, $0) }, uniquingKeysWith: { first, _ in first })

        var inserted = 0
        var updated = 0
        var names: [String] = []
        var touchedURLs: [String] = []

        for source in decoded {
            let rawJSON = source.toPrettyJSONString()
            if let hit = recordsByURL[source.bookSourceUrl] {
                hit.name = source.bookSourceName
                hit.groupName = source.bookSourceGroup ?? ""
                hit.rawJSON = rawJSON
                hit.updatedAt = .now
                updated += 1
            } else {
                let record = BookSourceRecord(
                    sourceURL: source.bookSourceUrl,
                    name: source.bookSourceName,
                    groupName: source.bookSourceGroup ?? "",
                    enabled: source.enabled,
                    rawJSON: rawJSON
                )
                modelContext.insert(record)
                recordsByURL[source.bookSourceUrl] = record
                inserted += 1
            }
            names.append(source.bookSourceName)
            touchedURLs.append(source.bookSourceUrl)
        }

        try modelContext.save()
        for url in touchedURLs {
            DiscoverExploreCache.shared.invalidate(sourceURL: url)
            LegadoUIBridge.shared.reLoginView(sourceKey: url)
        }
        return LegadoBookSourceImportSummary(inserted: inserted, updated: updated, sourceNames: names)
    }
}
