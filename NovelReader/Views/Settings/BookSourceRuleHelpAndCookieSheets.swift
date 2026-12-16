import SwiftUI
import UIKit

enum BookSourceRuleHelpTab: String, CaseIterable, Identifiable, Sendable {
    case syntax = "规则语法"
    case xpath = "XPath"
    case regex = "正则"
    case jsExtensions = "JS 扩展"

    var id: String { rawValue }
}

struct BookSourceRuleHelpEntry: Identifiable, Sendable {
    let id: String
    let title: String
    let summary: String
    let example: String
}

enum BookSourceRuleHelpDocument {
    static func entries(for tab: BookSourceRuleHelpTab) -> [BookSourceRuleHelpEntry] {
        switch tab {
        case .syntax:
            return [
                BookSourceRuleHelpEntry(
                    id: "syntax-css",
                    title: "CSS / 默认选择器（@css / class / tag）",
                    summary: "使用 @ 逐级向下选取，末尾指定属性或文本（text / textNodes / ownText / html / href / src）。",
                    example: "class.book-list@tag.li@tag.a.0@text"
                ),
                BookSourceRuleHelpEntry(
                    id: "syntax-jsonpath",
                    title: "JSONPath（$.）",
                    summary: "针对 JSON 接口直接按路径取值，支持数组通配 [*] 与过滤条件。",
                    example: "$.data.books[*].bookName"
                ),
                BookSourceRuleHelpEntry(
                    id: "syntax-combine",
                    title: "规则组合（&& / || / %%）",
                    summary: "&& 合并结果，|| 依次兜底取首个非空，%% 交替交叉合并两个列表。",
                    example: "class.cover@src||class.thumb@data-src"
                ),
                BookSourceRuleHelpEntry(
                    id: "syntax-url",
                    title: "请求参数与后台 WebView",
                    summary: "URL 后接逗号与 JSON 选项，支持 method、body、headers、webView、webJs 与 webViewDelayTime。",
                    example: "/search?q={{key}}&page={{page}},{\"webView\":true,\"webViewDelayTime\":1200}"
                ),
                BookSourceRuleHelpEntry(
                    id: "syntax-rate",
                    title: "限流配置（concurrentRate）",
                    summary: "书源顶层字段，支持毫秒间隔（如 1000）或窗口配额（如 3/1000 表示每 1000ms 最多 3 次请求）。",
                    example: "\"concurrentRate\": \"2/1000\""
                )
            ]
        case .xpath:
            return [
                BookSourceRuleHelpEntry(
                    id: "xpath-basic",
                    title: "节点与属性提取",
                    summary: "以 // 或 @XPath: 开头，通过 @attr 取属性，text() 取节点文本。",
                    example: "//div[@class='chapter-list']/a/@href"
                ),
                BookSourceRuleHelpEntry(
                    id: "xpath-contains",
                    title: "模糊匹配与排除",
                    summary: "使用 contains() 匹配动态类名，结合 not() 排除广告节点。",
                    example: "//div[contains(@class,'content')]//p[not(contains(@class,'ad'))]/text()"
                ),
                BookSourceRuleHelpEntry(
                    id: "xpath-position",
                    title: "索引定位（1-based）",
                    summary: "XPath 索引从 1 开始，支持 last() 定位最后一个元素。",
                    example: "//ul[@id='list']/li[position()>1]/a/text()"
                )
            ]
        case .regex:
            return [
                BookSourceRuleHelpEntry(
                    id: "regex-replace",
                    title: "末尾净化替换（##正则##替换）",
                    summary: "在任意规则后追加 ##pattern##replacement 清洗广告文本，留空替换值即删除。",
                    example: "id.content@html##(本章完|请收藏本站).*##"
                ),
                BookSourceRuleHelpEntry(
                    id: "regex-only-one",
                    title: "仅替换首个匹配（###）",
                    summary: "使用三个井号只替换第一处匹配，常用于去掉正文开头重复标题。",
                    example: "id.content@textNodes##^第.+?章.*?\\n###"
                ),
                BookSourceRuleHelpEntry(
                    id: "regex-capture",
                    title: "分组引用（$1 / $2）",
                    summary: "使用正则捕获组提取目标片段并重组输出。",
                    example: ":bookId=(\\d+)##$1"
                )
            ]
        case .jsExtensions:
            return [
                BookSourceRuleHelpEntry(
                    id: "js-eval",
                    title: "内联脚本（@js: / <js>）",
                    summary: "result 为上一步解析结果，baseUrl/key/page 为上下文变量，最后一行表达式即返回值。",
                    example: "@js:result.replace(/\\s+/g, ' ').trim()"
                ),
                BookSourceRuleHelpEntry(
                    id: "js-network",
                    title: "网络与加密桥接（java.*）",
                    summary: "支持 java.ajax / connect / post / md5Encode / base64Decode / createSymmetricCrypto。",
                    example: "@js:let r = java.ajax(baseUrl); java.md5Encode(r)"
                ),
                BookSourceRuleHelpEntry(
                    id: "js-captcha",
                    title: "验证码与浏览器验证",
                    summary: "触发原生图形验证码弹窗或内置 WebView 验证，自动同步源级 Cookie。",
                    example: "@js:let code = java.getVerificationCode(imgUrl); java.put('captcha', code)"
                ),
                BookSourceRuleHelpEntry(
                    id: "js-queryttf",
                    title: "字体反爬映射（java.queryTTF）",
                    summary: "纯 Swift CoreText 字形指纹解析，可对比混淆字体与标准字体的字形摘要。",
                    example: "@js:let f = java.queryTTF(fontB64); f.getGlyfByChar('一')"
                )
            ]
        }
    }
}

struct BookSourceRuleHelpSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var selectedTab: BookSourceRuleHelpTab = .syntax
    @State private var copiedEntryID: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("语法分类", selection: $selectedTab) {
                    ForEach(BookSourceRuleHelpTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                List {
                    ForEach(BookSourceRuleHelpDocument.entries(for: selectedTab)) { entry in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(entry.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Button {
                                    UIPasteboard.general.string = entry.example
                                    copiedEntryID = entry.id
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                        if copiedEntryID == entry.id { copiedEntryID = nil }
                                    }
                                } label: {
                                    Label(
                                        copiedEntryID == entry.id ? "已复制" : "复制",
                                        systemImage: copiedEntryID == entry.id ? "checkmark" : "doc.on.doc"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                }
                                .buttonStyle(.plain)
                            }

                            Text(entry.summary)
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)

                            Text(entry.example)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(palette.inkPrimary)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 4)
                        .studyListRow(palette)
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .studyCanvas(palette)
            .navigationTitle("书源规则速查")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

struct BookSourceCookieInspectorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let sourceName: String
    let sourceURL: String
    var store: LegadoRuntimeStore = .shared

    @State private var cookies: [HTTPCookie] = []
    @State private var statusMessage: String?
    @State private var showClearAlert = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(sourceName)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("当前共缓存 \(cookies.count) 条 Cookie（按书源隔离存储）")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)

                        HStack(spacing: 8) {
                            actionChip(title: "复制 Header", icon: "doc.on.doc") {
                                let header = cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                                UIPasteboard.general.string = header
                                showStatus(header.isEmpty ? "当前无 Cookie 可复制" : "已复制 Cookie Header")
                            }
                            actionChip(title: "导出 JSON", icon: "square.and.arrow.up") {
                                UIPasteboard.general.string = store.exportCookiesJSON(sourceKey: sourceURL)
                                showStatus("已导出 \(cookies.count) 条 Cookie JSON 到剪贴板")
                            }
                            actionChip(title: "导入 JSON", icon: "square.and.arrow.down") {
                                let raw = UIPasteboard.general.string ?? ""
                                let count = store.importCookiesJSON(raw, sourceKey: sourceURL)
                                reloadCookies()
                                showStatus(count > 0 ? "已导入 \(count) 条有效 Cookie" : "剪贴板未检测到有效 Cookie JSON")
                            }
                        }

                        if let statusMessage {
                            Text(statusMessage)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .padding(.vertical, 4)
                    .studyListRow(palette)
                }

                if cookies.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "暂无 Cookie",
                            systemImage: "key.horizontal",
                            description: Text("该书源尚未记录任何 Cookie，可通过登录、内置浏览器或导入 JSON 写入。")
                        )
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section("Cookie 明细") {
                        ForEach(Array(cookies.enumerated()), id: \.offset) { _, cookie in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(cookie.name)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(palette.inkPrimary)
                                    Spacer()
                                    if cookie.isSecure {
                                        badge("Secure")
                                    }
                                    if cookie.isHTTPOnly {
                                        badge("HttpOnly")
                                    }
                                }
                                Text("\(cookie.domain)\(cookie.path)")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                Text(cookie.value)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(palette.inkSecondary)
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 2)
                            .studyListRow(palette)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("Cookie 检查与备份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) {
                        showClearAlert = true
                    }
                    .disabled(cookies.isEmpty)
                }
            }
            .alert("清空该书源 Cookie？", isPresented: $showClearAlert) {
                Button("取消", role: .cancel) {}
                Button("确认清空", role: .destructive) {
                    store.clearAllCookies(sourceKey: sourceURL)
                    reloadCookies()
                    showStatus("已清空该书源的所有 Cookie")
                }
            } message: {
                Text("清空后可能需要重新登录该书源，不影响其他书源。")
            }
            .onAppear {
                reloadCookies()
            }
        }
    }

    private func actionChip(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(palette.cardElevated, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(palette.cardElevated, in: Capsule())
    }

    private func reloadCookies() {
        cookies = store.allCookies(sourceKey: sourceURL)
    }

    private func showStatus(_ text: String) {
        statusMessage = text
    }
}
