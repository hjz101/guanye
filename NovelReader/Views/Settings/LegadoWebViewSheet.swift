import SwiftUI
import WebKit

/// Built-in WKWebView modal triggered by Legado 3.0 `java.startBrowser` / `java.startBrowserAwait` / `java.showBrowser`.
/// Synchronizes cookies bidirectionally with `LegadoRuntimeStore` so authenticated sessions & verifications carry over.
struct LegadoWebViewSheet: View {
    let request: LegadoBrowserRequest
    let onFinish: (LegadoBrowserResult) -> Void

    @State private var currentURL: String = ""
    @State private var isLoading = true
    @State private var webViewRef: WKWebView?

    var body: some View {
        NavigationStack {
            LegadoWebViewRepresentable(
                request: request,
                currentURL: $currentURL,
                isLoading: $isLoading,
                webViewRef: $webViewRef
            )
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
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
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        Task { await syncCookiesAndDismiss() }
                    }
                    .fontWeight(.semibold)
                }
            }
            .overlay(alignment: .top) {
                if isLoading {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
        }
        .interactiveDismissDisabled(false)
        .onDisappear {
            // Ensure `startBrowserAwait` semaphore is never left dangling if user swipes sheet down
            Task { await syncCookiesAndDismiss() }
        }
    }

    @MainActor
    private func syncCookiesAndDismiss() async {
        guard let webView = webViewRef else {
            onFinish(LegadoBrowserResult(url: currentURL.isEmpty ? request.url : currentURL, body: ""))
            return
        }

        let finalURL = webView.url?.absoluteString ?? (currentURL.isEmpty ? request.url : currentURL)

        // Sync WKWebView cookies back into LegadoRuntimeStore
        let allCookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        var grouped: [String: [String]] = [:]
        for c in allCookies {
            let domain = c.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            guard !domain.isEmpty else { continue }
            grouped[domain, default: []].append("\(c.name)=\(c.value)")
        }
        for (domain, pairs) in grouped {
            let cookieStr = pairs.joined(separator: "; ")
            LegadoRuntimeStore.shared.setCookie(cookieStr, for: "https://\(domain)")
            let parts = domain.split(separator: ".")
            if parts.count > 2 {
                let rootDomain = parts.suffix(2).joined(separator: ".")
                LegadoRuntimeStore.shared.setCookie(cookieStr, for: "https://\(rootDomain)")
            }
        }

        let html = (try? await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String) ?? ""
        webViewRef = nil
        onFinish(LegadoBrowserResult(url: finalURL, body: html))
    }
}

private struct LegadoWebViewRepresentable: UIViewRepresentable {
    let request: LegadoBrowserRequest
    @Binding var currentURL: String
    @Binding var isLoading: Bool
    @Binding var webViewRef: WKWebView?

    func makeCoordinator() -> Coordinator {
        Coordinator(currentURL: $currentURL, isLoading: $isLoading)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = LegadoNetwork.defaultUserAgent
        webView.navigationDelegate = context.coordinator

        DispatchQueue.main.async {
            self.webViewRef = webView
        }

        if let html = request.htmlContent, !html.isEmpty {
            let base = URL(string: request.url)
            webView.loadHTMLString(html, baseURL: base)
        } else if let url = URL(string: request.url) {
            // Pre-seed stored cookies for target host before loading
            let storedCookie = LegadoRuntimeStore.shared.getCookie(for: request.url)
            var urlReq = URLRequest(url: url)
            if !storedCookie.isEmpty {
                urlReq.setValue(storedCookie, forHTTPHeaderField: "Cookie")
            }
            webView.load(urlReq)
        }

        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var currentURL: String
        @Binding var isLoading: Bool

        init(currentURL: Binding<String>, isLoading: Binding<Bool>) {
            _currentURL = currentURL
            _isLoading = isLoading
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
            currentURL = webView.url?.absoluteString ?? ""
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }
    }
}
