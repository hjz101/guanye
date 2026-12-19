import Foundation
import Observation
import SwiftSoup
import SwiftUI
import UIKit

struct EPUBFootnoteItem: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let label: String
    let body: String
}

struct EPUBParsedTable: Codable, Equatable, Sendable {
    let headers: [String]
    let rows: [[String]]
}

struct EPUBParsedCodeBlock: Codable, Equatable, Sendable {
    let language: String?
    let code: String
}

struct EPUBRichExtractionResult: Sendable {
    let plainText: String
    let footnotes: [EPUBFootnoteItem]
    let tables: [EPUBParsedTable]
    let codeBlocks: [EPUBParsedCodeBlock]
}

/// Parses EPUB 2/3 footnotes, structured tables, and monospace code blocks from XHTML chapters.
enum EPUBRichContentParser {
    nonisolated static let tableMarkerPrefix = "[[EPUB_TABLE:"
    nonisolated static let codeMarkerPrefix = "[[EPUB_CODE:"
    nonisolated static let markerSuffix = "]]"

    nonisolated static func extractRichContent(fromXHTML html: String) throws -> EPUBRichExtractionResult {
        let doc = try SwiftSoup.parse(html)
        try doc.select("script, style, head, rt, rp").remove()

        // 1. Collect footnote definitions (EPUB 3 aside[epub:type=footnote] + EPUB 2 referenced targets)
        var footnotesByID: [String: String] = [:]
        var orderedFootnotes: [EPUBFootnoteItem] = []
        var removedElements: [Element] = []

        if let asides = try? doc.select("aside") {
            for aside in asides {
                let epubType = ((try? aside.attr("epub:type")) ?? "").lowercased()
                let role = ((try? aside.attr("role")) ?? "").lowercased()
                let cls = ((try? aside.className()) ?? "").lowercased()
                if epubType.contains("footnote") || epubType.contains("endnote")
                    || role.contains("footnote") || cls.contains("footnote") {
                    let id = aside.id()
                    let bodyText = ((try? aside.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !id.isEmpty, !bodyText.isEmpty {
                        footnotesByID[id] = bodyText
                        removedElements.append(aside)
                    }
                }
            }
        }

        // Scan footnote reference links (`a[href^="#"]`)
        var footnoteCounter = 0
        var seenFootnoteIDs = Set<String>()
        if let links = try? doc.select("a[href]") {
            for link in links {
                let href = ((try? link.attr("href")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard let hashIdx = href.firstIndex(of: "#") else { continue }
                let targetID = String(href[href.index(after: hashIdx)...])
                guard !targetID.isEmpty else { continue }

                let epubType = ((try? link.attr("epub:type")) ?? "").lowercased()
                let role = ((try? link.attr("role")) ?? "").lowercased()
                let cls = ((try? link.className()) ?? "").lowercased()
                let isNoteRef = epubType.contains("noteref")
                    || role.contains("noteref")
                    || cls.contains("footnote")
                    || cls.contains("noteref")
                    || footnotesByID[targetID] != nil

                guard isNoteRef else { continue }

                var bodyText = footnotesByID[targetID]
                if bodyText == nil, let targetEl = try? doc.getElementById(targetID) {
                    let text = ((try? targetEl.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        bodyText = text
                        footnotesByID[targetID] = text
                        removedElements.append(targetEl)
                    }
                }

                if let resolvedBody = bodyText, !resolvedBody.isEmpty {
                    let displayLabel: String
                    if seenFootnoteIDs.insert(targetID).inserted {
                        footnoteCounter += 1
                        let rawLabel = ((try? link.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanLabel = rawLabel.isEmpty ? "\(footnoteCounter)" : rawLabel
                        orderedFootnotes.append(EPUBFootnoteItem(
                            id: targetID,
                            label: cleanLabel,
                            body: resolvedBody
                        ))
                        displayLabel = cleanLabel
                    } else {
                        displayLabel = orderedFootnotes.first(where: { $0.id == targetID })?.label ?? "\(footnoteCounter)"
                    }
                    _ = try? link.text(" [注\(displayLabel)] ")
                }
            }
        }

        for el in removedElements {
            try? el.remove()
        }

        // 2. Extract <table> and <pre> blocks in document order
        var extractedTables: [EPUBParsedTable] = []
        if let tables = try? doc.select("table") {
            for table in tables {
                if let parsed = parseTable(table) {
                    extractedTables.append(parsed)
                    let fallbackLines = formatTablePlainText(parsed)
                    _ = try? table.after("<p>\(escapeHTML(fallbackLines))</p>")
                    try? table.remove()
                }
            }
        }

        var extractedCodeBlocks: [EPUBParsedCodeBlock] = []
        if let preBlocks = try? doc.select("pre") {
            for pre in preBlocks {
                let codeEl = try? pre.select("code").first()
                let rawCode = ((try? codeEl?.text()) ?? (try? pre.text()) ?? "")
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .trimmingCharacters(in: .newlines)
                guard !rawCode.isEmpty else { continue }
                let cls = ((try? codeEl?.className()) ?? (try? pre.className()) ?? "")
                let lang = extractCodeLanguage(fromClassName: cls)
                let block = EPUBParsedCodeBlock(language: lang, code: rawCode)
                extractedCodeBlocks.append(block)
                let label = lang.map { "【代码 · \($0)】" } ?? "【代码】"
                _ = try? pre.after("<p>\(escapeHTML(label + "\n" + rawCode))</p>")
                try? pre.remove()
            }
        }

        let plainText = try LocalEPUBProvider.extractPlainText(fromXHTML: doc.outerHtml())
        return EPUBRichExtractionResult(
            plainText: plainText,
            footnotes: orderedFootnotes,
            tables: extractedTables,
            codeBlocks: extractedCodeBlocks
        )
    }

    nonisolated static func encodeTableMarker(_ table: EPUBParsedTable) -> String? {
        guard let data = try? JSONEncoder().encode(table) else { return nil }
        return "\(tableMarkerPrefix)\(data.base64EncodedString())\(markerSuffix)"
    }

    nonisolated static func decodeTableMarker(_ line: String) -> EPUBParsedTable? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(tableMarkerPrefix), trimmed.hasSuffix(markerSuffix) else { return nil }
        let start = trimmed.index(trimmed.startIndex, offsetBy: tableMarkerPrefix.count)
        let end = trimmed.index(trimmed.endIndex, offsetBy: -markerSuffix.count)
        guard let data = Data(base64Encoded: String(trimmed[start..<end])) else { return nil }
        return try? JSONDecoder().decode(EPUBParsedTable.self, from: data)
    }

    nonisolated static func encodeCodeMarker(_ block: EPUBParsedCodeBlock) -> String? {
        guard let data = try? JSONEncoder().encode(block) else { return nil }
        return "\(codeMarkerPrefix)\(data.base64EncodedString())\(markerSuffix)"
    }

    nonisolated static func decodeCodeMarker(_ line: String) -> EPUBParsedCodeBlock? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(codeMarkerPrefix), trimmed.hasSuffix(markerSuffix) else { return nil }
        let start = trimmed.index(trimmed.startIndex, offsetBy: codeMarkerPrefix.count)
        let end = trimmed.index(trimmed.endIndex, offsetBy: -markerSuffix.count)
        guard let data = Data(base64Encoded: String(trimmed[start..<end])) else { return nil }
        return try? JSONDecoder().decode(EPUBParsedCodeBlock.self, from: data)
    }

    private nonisolated static func parseTable(_ table: Element) -> EPUBParsedTable? {
        guard let trElements = try? table.select("tr"), !trElements.isEmpty else { return nil }
        var headers: [String] = []
        var rows: [[String]] = []
        for (rowIndex, tr) in trElements.enumerated() {
            let thCells = (try? tr.select("th").array()) ?? []
            let tdCells = (try? tr.select("td").array()) ?? []
            if rowIndex == 0 && !thCells.isEmpty {
                headers = thCells.map { ((try? $0.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            } else if !tdCells.isEmpty {
                rows.append(tdCells.map { ((try? $0.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) })
            } else if !thCells.isEmpty {
                rows.append(thCells.map { ((try? $0.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) })
            }
        }
        guard !headers.isEmpty || !rows.isEmpty else { return nil }
        return EPUBParsedTable(headers: headers, rows: rows)
    }

    private nonisolated static func formatTablePlainText(_ table: EPUBParsedTable) -> String {
        var lines: [String] = []
        if !table.headers.isEmpty {
            lines.append(table.headers.joined(separator: " ｜ "))
        }
        for row in table.rows {
            lines.append(row.joined(separator: " ｜ "))
        }
        return lines.joined(separator: "\n")
    }

    private nonisolated static func extractCodeLanguage(fromClassName className: String) -> String? {
        for token in className.split(whereSeparator: { $0.isWhitespace }) {
            let lower = token.lowercased()
            if lower.hasPrefix("language-") {
                let lang = String(lower.dropFirst("language-".count))
                if !lang.isEmpty { return lang }
            } else if lower.hasPrefix("lang-") {
                let lang = String(lower.dropFirst("lang-".count))
                if !lang.isEmpty { return lang }
            }
        }
        return nil
    }

    private nonisolated static func escapeHTML(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// Side-table runtime + disk-cached (`Caches/EPUBMeta`) store holding EPUB footnotes, tables, and code blocks.
@Observable
@MainActor
final class EPUBRichContentStore {
    static let shared = EPUBRichContentStore()

    private struct DiskPayload: Codable {
        let footnotes: [EPUBFootnoteItem]
        let tables: [EPUBParsedTable]
        let codeBlocks: [EPUBParsedCodeBlock]
    }

    private var footnotesByKey: [String: [EPUBFootnoteItem]] = [:]
    private var tablesByKey: [String: [EPUBParsedTable]] = [:]
    private var codeBlocksByKey: [String: [EPUBParsedCodeBlock]] = [:]
    private var insertionOrder: [String] = []
    @ObservationIgnored private var diskCheckedKeys: Set<String> = []
    private let maxCachedChapters = 24
    private nonisolated static let ioQueue = DispatchQueue(label: "com.novelreader.epubmeta.io", qos: .utility)

    func store(
        bookID: UUID,
        chapterURL: String,
        footnotes: [EPUBFootnoteItem],
        tables: [EPUBParsedTable],
        codeBlocks: [EPUBParsedCodeBlock]
    ) {
        let key = Self.key(bookID: bookID, chapterURL: chapterURL)
        diskCheckedKeys.insert(key)
        footnotesByKey[key] = footnotes
        tablesByKey[key] = tables
        codeBlocksByKey[key] = codeBlocks
        insertionOrder.removeAll { $0 == key }
        insertionOrder.append(key)
        while insertionOrder.count > maxCachedChapters {
            let evicted = insertionOrder.removeFirst()
            footnotesByKey.removeValue(forKey: evicted)
            tablesByKey.removeValue(forKey: evicted)
            codeBlocksByKey.removeValue(forKey: evicted)
        }
        let targetURL = Self.diskCacheURL(bookID: bookID, chapterURL: chapterURL)
        let payload = DiskPayload(footnotes: footnotes, tables: tables, codeBlocks: codeBlocks)
        if let data = try? JSONEncoder().encode(payload) {
            Self.ioQueue.async {
                try? FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: targetURL, options: .atomic)
            }
        }
    }

    func footnotes(for bookID: UUID, chapterURL: String) -> [EPUBFootnoteItem] {
        footnotesByKey[Self.key(bookID: bookID, chapterURL: chapterURL)] ?? []
    }

    func tables(for bookID: UUID, chapterURL: String) -> [EPUBParsedTable] {
        tablesByKey[Self.key(bookID: bookID, chapterURL: chapterURL)] ?? []
    }

    func codeBlocks(for bookID: UUID, chapterURL: String) -> [EPUBParsedCodeBlock] {
        codeBlocksByKey[Self.key(bookID: bookID, chapterURL: chapterURL)] ?? []
    }

    /// Asynchronously hydrates cached EPUB footnotes/tables/code blocks from disk once per chapter key.
    func preloadFromDiskIfNeeded(bookID: UUID, chapterURL: String) {
        let key = Self.key(bookID: bookID, chapterURL: chapterURL)
        guard !diskCheckedKeys.contains(key) else { return }
        diskCheckedKeys.insert(key)
        guard footnotesByKey[key] == nil, tablesByKey[key] == nil, codeBlocksByKey[key] == nil else { return }
        let url = Self.diskCacheURL(bookID: bookID, chapterURL: chapterURL)
        Self.ioQueue.async { [weak self] in
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(DiskPayload.self, from: data) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.footnotesByKey[key] == nil else { return }
                self.footnotesByKey[key] = decoded.footnotes
                self.tablesByKey[key] = decoded.tables
                self.codeBlocksByKey[key] = decoded.codeBlocks
            }
        }
    }

    private static func key(bookID: UUID, chapterURL: String) -> String {
        "\(bookID.uuidString)|\(chapterURL)"
    }

    private static func diskCacheURL(bookID: UUID, chapterURL: String) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let safeHash = String(ChapterBilingualDiskCache.sha256Hex(of: chapterURL).prefix(24))
        return caches
            .appendingPathComponent("EPUBMeta", isDirectory: true)
            .appendingPathComponent(bookID.uuidString, isDirectory: true)
            .appendingPathComponent("\(safeHash).json")
    }
}

// MARK: - Floating Footnote & Rich Block Inspector Host (Zero extra @State in ReaderView)

struct EPUBFootnoteFloatingHostView: View {
    let bookID: UUID
    let chapterURL: String
    let palette: AppSkinPalette
    let hidden: Bool

    @State private var showRichPanel = false
    @State private var selectedFootnoteIndex = 0
    @State private var copiedCodeIndex: Int? = nil

    private let store = EPUBRichContentStore.shared

    var body: some View {
        let footnotes = store.footnotes(for: bookID, chapterURL: chapterURL)
        let tables = store.tables(for: bookID, chapterURL: chapterURL)
        let codes = store.codeBlocks(for: bookID, chapterURL: chapterURL)
        let totalRichCount = footnotes.count + tables.count + codes.count

        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .task(id: "\(bookID.uuidString)|\(chapterURL)") {
                store.preloadFromDiskIfNeeded(bookID: bookID, chapterURL: chapterURL)
            }

        if !hidden, totalRichCount > 0 {
            ZStack {
                if !showRichPanel {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Button {
                                selectedFootnoteIndex = 0
                                withAnimation(AppMotion.snappy) {
                                    showRichPanel = true
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: footnotes.isEmpty ? "tablecells" : "text.quote")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                    Text(badgeLabel(footnotes: footnotes.count, tables: tables.count, codes: codes.count))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(palette.inkPrimary)
                                }
                                .padding(.horizontal, 12)
                                .frame(minWidth: 44, minHeight: 44)
                                .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                                .shadow(color: palette.shelfShadow, radius: 8, y: 3)
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 16)
                            .padding(.bottom, 58)
                        }
                    }
                    .transition(.opacity)
                } else {
                    VStack {
                        Spacer()
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Image(systemName: "book.pages.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(palette.accent)
                                Text("本章精排注释与图表")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Spacer()
                                Button {
                                    withAnimation(AppMotion.snappy) { showRichPanel = false }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(palette.inkMuted)
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.plain)
                            }

                            ScrollView {
                                VStack(alignment: .leading, spacing: 12) {
                                    if !footnotes.isEmpty {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Text("脚注（\(footnotes.count)）")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(palette.inkSecondary)
                                            ForEach(Array(footnotes.enumerated()), id: \.element.id) { idx, fn in
                                                VStack(alignment: .leading, spacing: 4) {
                                                    Text("注 \(fn.label)")
                                                        .font(.caption2.weight(.bold))
                                                        .foregroundStyle(palette.accent)
                                                    Text(fn.body)
                                                        .font(.caption)
                                                        .foregroundStyle(palette.inkPrimary)
                                                        .lineSpacing(3.5)
                                                }
                                                .padding(10)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .studyCard(palette, cornerRadius: 12)
                                                .id("fn-\(idx)")
                                            }
                                        }
                                    }

                                    ForEach(Array(tables.enumerated()), id: \.offset) { idx, table in
                                        EPUBTableCardView(table: table, index: idx + 1, palette: palette)
                                    }

                                    ForEach(Array(codes.enumerated()), id: \.offset) { idx, block in
                                        EPUBCodeBlockCardView(
                                            block: block,
                                            isCopied: copiedCodeIndex == idx,
                                            palette: palette
                                        ) {
                                            UIPasteboard.general.string = block.code
                                            copiedCodeIndex = idx
                                        }
                                    }
                                }
                            }
                            .frame(maxHeight: 340)
                        }
                        .padding(16)
                        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .shadow(color: palette.shelfShadow, radius: 14, y: 5)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 16)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onChange(of: chapterURL) { _, _ in
                showRichPanel = false
                copiedCodeIndex = nil
            }
        }
    }

    private func badgeLabel(footnotes: Int, tables: Int, codes: Int) -> String {
        var parts: [String] = []
        if footnotes > 0 { parts.append("\(footnotes) 脚注") }
        if tables > 0 { parts.append("\(tables) 表格") }
        if codes > 0 { parts.append("\(codes) 代码") }
        return parts.joined(separator: " · ")
    }
}

struct EPUBTableCardView: View {
    let table: EPUBParsedTable
    let index: Int
    let palette: AppSkinPalette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("表格 \(index)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    if !table.headers.isEmpty {
                        HStack(spacing: 0) {
                            ForEach(Array(table.headers.enumerated()), id: \.offset) { _, cell in
                                Text(cell)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(palette.inkPrimary)
                                    .frame(minWidth: 88, alignment: .leading)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                            }
                        }
                        .background(palette.accent.opacity(0.10))
                        Divider().opacity(0.4)
                    }
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIdx, row in
                        HStack(spacing: 0) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(cell)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkSecondary)
                                    .frame(minWidth: 88, alignment: .leading)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                            }
                        }
                        if rowIdx + 1 < table.rows.count {
                            Divider().opacity(0.25)
                        }
                    }
                }
            }
            .studyCard(palette, cornerRadius: 12)
        }
    }
}

struct EPUBCodeBlockCardView: View {
    let block: EPUBParsedCodeBlock
    let isCopied: Bool
    let palette: AppSkinPalette
    let onCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(block.language.map { "代码块 · \($0)" } ?? "代码块")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Button(action: onCopy) {
                    Label(isCopied ? "已复制" : "复制代码", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: true) {
                Text(block.code)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(palette.inkPrimary)
                    .textSelection(.enabled)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .studyCard(palette, cornerRadius: 12)
        }
    }
}
