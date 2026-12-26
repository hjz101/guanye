import Foundation
import SwiftUI
import UIKit
import WebKit

// MARK: - Legado Concurrent Rate Limiter (`concurrentRate`: "1000" or "3/1000")

/// Thread-safe per-source rate limiter compatible with Android Legado 3.0 `concurrentRate`:
/// - `"1000"` -> max 1 request per 1000 ms
/// - `"3/1000"` -> max 3 requests per 1000 ms sliding window
final class LegadoConcurrentRateLimiter: @unchecked Sendable {
    static let shared = LegadoConcurrentRateLimiter()

    struct RateSpec: Equatable, Sendable {
        let maxRequests: Int
        let windowMilliseconds: Int
    }

    private let lock = NSLock()
    private var timestampsBySource: [String: [TimeInterval]] = [:]

    /// Parses Legado 3.0 `concurrentRate` string (`"1000"` or `"3/1000"`).
    /// Returns `nil` when empty, zero, or invalid (meaning unlimited).
    static func parseRateSpec(_ raw: String?) -> RateSpec? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.contains("/") {
            let parts = trimmed.split(separator: "/", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard parts.count == 2,
                  let count = Int(parts[0]),
                  count > 0 else {
                return nil
            }
            let windowMs: Int
            if parts[1].contains("."), let seconds = Double(parts[1]), seconds > 0 {
                windowMs = max(1, Int((seconds * 1000.0).rounded()))
            } else if let ms = Int(parts[1]), ms > 0 {
                windowMs = ms
            } else {
                return nil
            }
            return RateSpec(maxRequests: min(count, 100), windowMilliseconds: min(windowMs, 60_000))
        }

        if trimmed.contains("."), let seconds = Double(trimmed), seconds > 0 {
            return RateSpec(maxRequests: 1, windowMilliseconds: min(max(1, Int((seconds * 1000.0).rounded())), 60_000))
        }
        if let intervalMs = Int(trimmed), intervalMs > 0 {
            return RateSpec(maxRequests: 1, windowMilliseconds: min(intervalMs, 60_000))
        }
        return nil
    }

    func reset(sourceKey: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if let sourceKey {
            timestampsBySource.removeValue(forKey: sourceKey)
        } else {
            timestampsBySource.removeAll()
        }
    }

    /// Computes how many seconds the caller must wait, or reserves a slot immediately if available.
    private func reserveOrDelay(sourceKey: String, spec: RateSpec, now: TimeInterval) -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        let windowSec = Double(spec.windowMilliseconds) / 1000.0
        var history = timestampsBySource[sourceKey] ?? []
        history.removeAll { now - $0 >= windowSec }

        if history.count < spec.maxRequests {
            history.append(now)
            timestampsBySource[sourceKey] = history
            return 0
        }

        let oldest = history[0]
        let delay = max(0.01, windowSec - (now - oldest))
        timestampsBySource[sourceKey] = history
        return delay
    }

    func waitIfNeeded(sourceKey: String, concurrentRate: String?) async throws {
        guard !sourceKey.isEmpty, let spec = Self.parseRateSpec(concurrentRate) else { return }
        while true {
            try Task.checkCancellation()
            let now = ProcessInfo.processInfo.systemUptime
            let delay = reserveOrDelay(sourceKey: sourceKey, spec: spec, now: now)
            if delay <= 0 { return }
            let capped = min(delay, 10.0)
            try await Task.sleep(for: .milliseconds(Int((capped * 1000).rounded(.up))))
        }
    }

    func waitIfNeededSync(sourceKey: String, concurrentRate: String?) throws {
        guard !sourceKey.isEmpty, let spec = Self.parseRateSpec(concurrentRate) else { return }
        while true {
            if let execution = LegadoExecutor.current {
                try execution.check()
            }
            let now = ProcessInfo.processInfo.systemUptime
            let delay = reserveOrDelay(sourceKey: sourceKey, spec: spec, now: now)
            if delay <= 0 { return }
            let end = now + min(delay, 10.0)
            while ProcessInfo.processInfo.systemUptime < end {
                if let execution = LegadoExecutor.current {
                    try execution.check()
                }
                Thread.sleep(forTimeInterval: min(0.025, max(0, end - ProcessInfo.processInfo.systemUptime)))
            }
        }
    }
}

// MARK: - General-Purpose Backstage WKWebView Fetcher (`webView: true` + `webJs`)

/// Renders dynamic/anti-bot HTML pages in an isolated, ephemeral off-screen `WKWebView`
/// when a Legado URL option or `ruleContent` specifies `webView: true`.
/// Always syncs cookies back to `LegadoRuntimeStore` and tears down immediately on completion.
@MainActor
final class LegadoBackstageWebView: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<LegadoHTTPResponse, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var delayTask: Task<Void, Never>?
    private let webJs: String?
    private let delayMs: Int
    private let sourceKey: String
    private let enabledCookieJar: Bool
    private let store: LegadoRuntimeStore
    private let fallbackURL: String
    private var hasFinished = false

    private init(
        webJs: String?,
        delayMs: Int,
        sourceKey: String,
        enabledCookieJar: Bool,
        store: LegadoRuntimeStore,
        fallbackURL: String
    ) {
        self.webJs = webJs
        self.delayMs = min(max(delayMs, 0), 8_000)
        self.sourceKey = sourceKey
        self.enabledCookieJar = enabledCookieJar
        self.store = store
        self.fallbackURL = fallbackURL
    }

    static func fetch(
        request: URLRequest,
        webJs: String?,
        delayMs: Int = 0,
        sourceKey: String,
        enabledCookieJar: Bool,
        store: LegadoRuntimeStore = .shared,
        timeoutSeconds: Double = 18.0
    ) async throws -> LegadoHTTPResponse {
        let loader = LegadoBackstageWebView(
            webJs: webJs,
            delayMs: delayMs,
            sourceKey: sourceKey,
            enabledCookieJar: enabledCookieJar,
            store: store,
            fallbackURL: request.url?.absoluteString ?? ""
        )
        return try await loader.run(request: request, timeoutSeconds: timeoutSeconds)
    }

    private func run(request: URLRequest, timeoutSeconds: Double) async throws -> LegadoHTTPResponse {
        guard let reqURL = request.url,
              let reqScheme = reqURL.scheme?.lowercased(),
              (reqScheme == "http" || reqScheme == "https"),
              WebArticleImporter.isAllowedBookSourceURL(reqURL, sourceBaseURL: sourceKey) else {
            throw BookProviderError.networkError("已拦截不安全的非公网或非 HTTP(S) 后台网页请求")
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        if enabledCookieJar {
            let existing = store.allCookies(sourceKey: sourceKey)
            for cookie in existing {
                await config.websiteDataStore.httpCookieStore.setCookie(cookie)
            }
        }

        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        if let ua = request.value(forHTTPHeaderField: "User-Agent"), !ua.isEmpty {
            view.customUserAgent = ua
        } else {
            view.customUserAgent = LegadoNetwork.defaultUserAgent
        }
        view.navigationDelegate = self
        self.webView = view

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                self.continuation = cont
                self.timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(max(4.0, timeoutSeconds)))
                    self?.completeWithFailure(BookProviderError.networkError("后台 WebView 渲染超时"))
                }
                view.load(request)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.completeWithFailure(CancellationError())
            }
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
        if scheme == "about" {
            decisionHandler(.allow)
        } else if (scheme == "http" || scheme == "https"),
                  let navURL = navigationAction.request.url,
                  WebArticleImporter.isAllowedBookSourceURL(navURL, sourceBaseURL: sourceKey) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !hasFinished else { return }
        delayTask?.cancel()
        delayTask = Task { [weak self] in
            guard let self else { return }
            if self.delayMs > 0 {
                try? await Task.sleep(for: .milliseconds(self.delayMs))
            }
            guard !Task.isCancelled, !self.hasFinished else { return }
            await self.extractAndFinish(from: webView)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
        completeWithFailure(BookProviderError.networkError("后台 WebView 加载失败：\(error.localizedDescription)"))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled { return }
        completeWithFailure(BookProviderError.networkError("后台 WebView 连接失败：\(error.localizedDescription)"))
    }

    private func extractAndFinish(from webView: WKWebView) async {
        guard !hasFinished else { return }
        let script: String
        if let customJS = webJs?.trimmingCharacters(in: .whitespacesAndNewlines), !customJS.isEmpty {
            script = customJS
        } else {
            script = "document.documentElement ? document.documentElement.outerHTML : ''"
        }

        var body = ""
        do {
            let value = try await webView.evaluateJavaScript(script)
            if let s = value as? String {
                body = s
            } else if let obj = value {
                body = "\(obj)"
            }
        } catch {
            // Fallback to outerHTML if custom webJs threw
            if let fallback = try? await webView.evaluateJavaScript("document.documentElement ? document.documentElement.outerHTML : ''") as? String {
                body = fallback
            }
        }

        if enabledCookieJar {
            let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            if !cookies.isEmpty {
                store.synchronizeBrowserCookies(cookies, sourceKey: sourceKey)
            }
        }

        let finalURL = webView.url?.absoluteString ?? fallbackURL
        let response = LegadoHTTPResponse(finalURL: finalURL, body: body, statusCode: 200, headers: [:])
        completeWithSuccess(response)
    }

    private func completeWithSuccess(_ response: LegadoHTTPResponse) {
        guard !hasFinished else { return }
        hasFinished = true
        let cont = continuation
        teardown()
        cont?.resume(returning: response)
    }

    private func completeWithFailure(_ error: Error) {
        guard !hasFinished else { return }
        hasFinished = true
        let cont = continuation
        teardown()
        cont?.resume(throwing: error)
    }

    private func teardown() {
        timeoutTask?.cancel()
        timeoutTask = nil
        delayTask?.cancel()
        delayTask = nil
        continuation = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
    }
}

// MARK: - Interactive Graphic Verification Code (`java.getVerificationCode`)

struct LegadoVerificationCodeRequest: Identifiable, Sendable {
    let id: UUID
    let imageURL: String
    let sourceName: String
    let sourceKey: String
    let baseUrl: String
    let sourceHeaderJSON: String?
    let enabledCookieJar: Bool
    let store: LegadoRuntimeStore
}

final class LegadoVerificationWait: @unchecked Sendable {
    let requestID = UUID()
    let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var completed = false
    private var code = ""

    var isComplete: Bool {
        lock.withLock { completed }
    }

    var value: String {
        lock.withLock { code }
    }

    func complete(_ result: String) {
        let shouldSignal = lock.withLock { () -> Bool in
            guard !completed else { return false }
            completed = true
            code = result
            return true
        }
        if shouldSignal {
            semaphore.signal()
        }
    }
}

struct LegadoVerificationCodeSheet: View {
    let request: LegadoVerificationCodeRequest
    let palette: AppSkinPalette
    let onComplete: (String) -> Void

    @State private var inputCode = ""
    @State private var imageData: Data?
    @State private var isLoadingImage = true
    @State private var loadError: String?
    @State private var didSubmit = false
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(request.sourceName.isEmpty ? "书源图形验证码" : "\(request.sourceName) · 验证码")
                        .font(.headline)
                        .foregroundStyle(palette.inkPrimary)
                    Text("请输入下方图片中的验证码，提交后将自动继续书源请求。")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(palette.cardElevated)
                        .frame(height: 112)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
                        )

                    if isLoadingImage {
                        ProgressView()
                            .tint(palette.accent)
                    } else if let data = imageData, let uiImg = UIImage(data: data) {
                        Image(uiImage: uiImg)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 96)
                            .padding(8)
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(palette.inkMuted)
                            Text(loadError ?? "验证码图片加载失败")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.horizontal, 12)
                    }
                }
                .onTapGesture {
                    Task { await loadCaptchaImage() }
                }

                HStack(spacing: 10) {
                    TextField("输入验证码", text: $inputCode)
                        .focused($isFocused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .submitLabel(.done)
                        .onSubmit { submit() }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
                        )

                    Button {
                        Task { await loadCaptchaImage() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .frame(width: 44, height: 44)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("刷新验证码")
                }

                HStack(spacing: 10) {
                    Button {
                        cancel()
                    } label: {
                        Text("取消")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        submit()
                    } label: {
                        Text("提交验证")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(inputCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Spacer(minLength: 0)
            }
            .padding(18)
            .studyCanvas(palette)
            .navigationTitle("图形验证码")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                await loadCaptchaImage()
                isFocused = true
            }
            .onDisappear {
                if !didSubmit {
                    onComplete("")
                }
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func submit() {
        guard !didSubmit else { return }
        didSubmit = true
        onComplete(inputCode.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func cancel() {
        guard !didSubmit else { return }
        didSubmit = true
        onComplete("")
    }

    private func loadCaptchaImage() async {
        isLoadingImage = true
        loadError = nil
        defer { isLoadingImage = false }

        let raw = request.imageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.lowercased().hasPrefix("data:image"),
           let comma = raw.firstIndex(of: ",") {
            let b64 = String(raw[raw.index(after: comma)...])
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\r", with: "")
            if let decoded = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), !decoded.isEmpty {
                imageData = decoded
                return
            }
        }

        do {
            let urlRequest = try LegadoNetwork.mediaBrowserRequest(
                urlSpec: raw,
                baseUrl: request.baseUrl,
                sourceHeaderJSON: request.sourceHeaderJSON,
                store: request.store,
                sourceKey: request.sourceKey,
                enabledCookieJar: request.enabledCookieJar
            )
            let (data, response) = try await LegadoNetwork.session.data(for: urlRequest)
            if let http = response as? HTTPURLResponse,
               request.enabledCookieJar,
               let url = http.url ?? urlRequest.url {
                request.store.captureResponseCookies(from: http, url: url, sourceKey: request.sourceKey)
            }
            if !data.isEmpty {
                imageData = data
            } else {
                loadError = "未收到验证码图片数据"
            }
        } catch {
            loadError = error.localizedDescription
        }
    }
}
