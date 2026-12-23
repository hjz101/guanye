import SwiftUI
import UIKit

/// Lightweight native SwiftUI Markdown renderer for AI reading companion answers.
/// Handles headings, bullet/numbered lists, blockquotes, dividers, and inline bold/italic/code
/// while degrading gracefully on incomplete streaming Markdown fragments.
/// Uses an in-memory LRU cache for settled turns and renders lightweight plain text while streaming
/// so rapid SSE deltas and scrolling stay at 120fps.
struct AICompanionMarkdownView: View {
    let text: String
    let palette: AppSkinPalette
    var fontSize: CGFloat = 14.5
    var isStreaming: Bool = false

    fileprivate enum Block: Identifiable {
        case heading(id: Int, level: Int, text: AttributedString)
        case bullet(id: Int, marker: String, text: AttributedString)
        case quote(id: Int, text: AttributedString)
        case divider(id: Int)
        case paragraph(id: Int, text: AttributedString)

        var id: Int {
            switch self {
            case .heading(let id, _, _),
                 .bullet(let id, _, _),
                 .quote(let id, _),
                 .divider(let id),
                 .paragraph(let id, _):
                return id
            }
        }
    }

    var body: some View {
        if isStreaming {
            Text(text)
                .font(.bookSerif(size: fontSize, weight: .regular))
                .lineSpacing(5.5)
                .foregroundStyle(palette.inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let blocks = AICompanionMarkdownCache.blocks(for: text)
            VStack(alignment: .leading, spacing: 7) {
                ForEach(blocks) { block in
                    blockView(block)
                }
            }
            .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .heading(_, let level, let content):
            Text(content)
                .font(.bookSerif(size: level <= 2 ? fontSize + 2 : fontSize + 0.5, weight: .bold))
                .foregroundStyle(palette.inkPrimary)
                .padding(.top, level <= 2 ? 4 : 2)
        case .bullet(_, let marker, let content):
            HStack(alignment: .top, spacing: 7) {
                Text(marker)
                    .font(.system(size: fontSize - 1, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.accent)
                    .frame(minWidth: 14, alignment: .leading)
                Text(content)
                    .font(.bookSerif(size: fontSize, weight: .regular))
                    .lineSpacing(5)
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .quote(_, let content):
            HStack(alignment: .top, spacing: 9) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(palette.accent.opacity(0.65))
                    .frame(width: 2.5)
                Text(content)
                    .font(.bookSerif(size: fontSize - 0.5, weight: .regular))
                    .lineSpacing(4.5)
                    .foregroundStyle(palette.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 10)
            .background(palette.cardElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        case .divider:
            Divider().opacity(0.35).padding(.vertical, 2)
        case .paragraph(_, let content):
            Text(content)
                .font(.bookSerif(size: fontSize, weight: .regular))
                .lineSpacing(5.5)
                .foregroundStyle(palette.inkPrimary)
        }
    }
}

@MainActor
private enum AICompanionMarkdownCache {
    private final class Box: NSObject {
        let blocks: [AICompanionMarkdownView.Block]
        init(_ blocks: [AICompanionMarkdownView.Block]) { self.blocks = blocks }
    }

    private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 64
        return c
    }()

    static func blocks(for text: String) -> [AICompanionMarkdownView.Block] {
        let key = text as NSString
        if let hit = cache.object(forKey: key) {
            return hit.blocks
        }
        let parsed = parseBlocks(text)
        cache.setObject(Box(parsed), forKey: key)
        return parsed
    }

    private static func parseInline(_ raw: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attr = try? AttributedString(markdown: raw, options: options) {
            return attr
        }
        return AttributedString(raw)
    }

    private static func parseBlocks(_ text: String) -> [AICompanionMarkdownView.Block] {
        let rawLines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [AICompanionMarkdownView.Block] = []
        var paragraphBuffer: [String] = []
        var nextID = 0

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            paragraphBuffer.removeAll(keepingCapacity: true)
            if !joined.isEmpty {
                blocks.append(.paragraph(id: nextID, text: parseInline(joined)))
                nextID += 1
            }
        }

        for rawLine in rawLines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                blocks.append(.divider(id: nextID))
                nextID += 1
                continue
            }
            if let heading = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(.heading(id: nextID, level: heading.level, text: parseInline(heading.text)))
                nextID += 1
                continue
            }
            if trimmed.hasPrefix(">") {
                flushParagraph()
                let body = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if !body.isEmpty {
                    blocks.append(.quote(id: nextID, text: parseInline(body)))
                    nextID += 1
                }
                continue
            }
            if let bullet = parseBullet(trimmed) {
                flushParagraph()
                blocks.append(.bullet(id: nextID, marker: bullet.marker, text: parseInline(bullet.text)))
                nextID += 1
                continue
            }
            paragraphBuffer.append(rawLine)
        }
        flushParagraph()
        return blocks
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        var hashes = 0
        for ch in line {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard hashes >= 1 && hashes <= 4 else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (hashes, title)
    }

    private static func parseBullet(_ line: String) -> (marker: String, text: String)? {
        for prefix in ["- ", "* ", "• ", "· "] where line.hasPrefix(prefix) {
            let body = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return body.isEmpty ? nil : ("•", body)
        }
        var digits = ""
        var idx = line.startIndex
        while idx < line.endIndex, line[idx].isNumber, digits.count < 3 {
            digits.append(line[idx])
            idx = line.index(after: idx)
        }
        if !digits.isEmpty, idx < line.endIndex {
            let sep = line[idx]
            if sep == "." || sep == "、" {
                let after = line.index(after: idx)
                let body = String(line[after...]).trimmingCharacters(in: .whitespaces)
                if !body.isEmpty {
                    return ("\(digits).", body)
                }
            }
        }
        return nil
    }
}

/// Collapsible reasoning/thinking trace shown cleanly above an assistant reply.
struct AICompanionThinkingDisclosure: View {
    let thinkingText: String
    let durationSeconds: Double?
    let isStreaming: Bool
    let palette: AppSkinPalette

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    if isStreaming {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "brain.head.profile")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)
                    }
                    Text(headerTitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.inkSecondary)
                    Spacer(minLength: 4)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(thinkingText.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.caption)
                    .lineSpacing(4)
                    .foregroundStyle(palette.inkMuted)
                    .textSelection(.enabled)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(palette.cardElevated.opacity(0.75), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var headerTitle: String {
        if isStreaming {
            return "深度思考中…"
        }
        if let durationSeconds {
            return String(format: "已完成思考（%.1fs）", durationSeconds)
        }
        return "查看思考过程"
    }
}

/// Renders one user or assistant turn with Markdown, reasoning fold, clickable chapter citations,
/// follow-up suggestion pills, and note/memory/regenerate actions.
struct AICompanionTurnCardView: View {
    let turn: AICompanionTurn
    let isLastAssistant: Bool
    let isRequestRunning: Bool
    let maxSpoilerChapterIndex: Int
    let chapterTitles: [String]
    let isSavedAsNote: Bool
    let isSavedAsDigest: Bool
    var isSpeaking: Bool = false
    let palette: AppSkinPalette
    let onJumpToChapter: ((Int) -> Void)?
    let onSelectFollowUp: (String) -> Void
    let onRegenerate: () -> Void
    let onSaveNote: () -> Void
    let onSaveDigest: () -> Void
    var onSpeak: (() -> Void)? = nil
    var onMakeQuoteCard: (() -> Void)? = nil

    @State private var didCopy = false
    @State private var cachedCitedChapters: [Int] = []

    var body: some View {
        switch turn.role {
        case .user:
            HStack {
                Spacer(minLength: 44)
                Text(turn.displayText)
                    .font(.subheadline)
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(palette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        case .assistant:
            assistantCard
                .onAppear { refreshCitedChapters() }
                .onChange(of: turn.isStreaming) { _, _ in refreshCitedChapters() }
        }
    }

    private func refreshCitedChapters() {
        guard !turn.isStreaming, onJumpToChapter != nil, !turn.displayText.isEmpty else {
            cachedCitedChapters = []
            return
        }
        cachedCitedChapters = AIReadingContext.extractCitedChapterIndices(
            from: turn.displayText,
            maxChapterIndex: maxSpoilerChapterIndex,
            chapterTitles: chapterTitles
        )
    }

    private var assistantCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text(turn.chapterIndex.map { "伴读 · 截至第 \($0 + 1) 章" } ?? "伴读 · 严防剧透")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Spacer()
                if turn.isStreaming {
                    ProgressView().controlSize(.mini)
                }
            }

            if !turn.thinkingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                AICompanionThinkingDisclosure(
                    thinkingText: turn.thinkingText,
                    durationSeconds: turn.thinkingDurationSeconds,
                    isStreaming: turn.isStreaming && turn.displayText.isEmpty,
                    palette: palette
                )
            }

            if turn.displayText.isEmpty {
                if turn.thinkingText.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在结合已读记忆梳理…")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.vertical, 4)
                }
            } else {
                AICompanionMarkdownView(text: turn.displayText, palette: palette, isStreaming: turn.isStreaming)
            }

            if !cachedCitedChapters.isEmpty, let onJumpToChapter {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(cachedCitedChapters.prefix(6), id: \.self) { idx in
                            Button {
                                onJumpToChapter(idx)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.uturn.backward")
                                        .font(.system(size: 9, weight: .semibold))
                                    Text("第\(idx + 1)章")
                                        .font(.caption2.weight(.medium))
                                }
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(palette.accent.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if !turn.isStreaming, !turn.displayText.isEmpty {
                Divider().opacity(0.25)
                actionRow
            }

            if isLastAssistant, !turn.isStreaming, !turn.suggestedFollowUps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(turn.suggestedFollowUps, id: \.self) { suggestion in
                        Button {
                            onSelectFollowUp(suggestion)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.turn.down.right")
                                    .font(.caption2)
                                    .foregroundStyle(palette.accent)
                                Text(suggestion)
                                    .font(.caption)
                                    .foregroundStyle(palette.inkPrimary)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isRequestRunning)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16)
    }

    private var actionRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                Button {
                    onSaveNote()
                } label: {
                    Label(isSavedAsNote ? "已存批注" : "存批注", systemImage: isSavedAsNote ? "checkmark.circle.fill" : "bookmark")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(isSavedAsNote ? palette.accent : palette.inkSecondary)
                }
                .buttonStyle(.plain)
                .disabled(isSavedAsNote)

                Button {
                    onSaveDigest()
                } label: {
                    Label(isSavedAsDigest ? "已入记忆" : "存入剧情记忆", systemImage: isSavedAsDigest ? "checkmark.seal.fill" : "brain")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(isSavedAsDigest ? palette.accent : palette.inkSecondary)
                }
                .buttonStyle(.plain)
                .disabled(isSavedAsDigest)

                if let onSpeak {
                    Button {
                        onSpeak()
                    } label: {
                        Label(isSpeaking ? "停止朗读" : "朗读", systemImage: isSpeaking ? "stop.circle.fill" : "speaker.wave.2")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(isSpeaking ? palette.accent : palette.inkSecondary)
                    }
                    .buttonStyle(.plain)
                }

                if let onMakeQuoteCard {
                    Button {
                        onMakeQuoteCard()
                    } label: {
                        Label("金句卡", systemImage: "photo.on.rectangle.angled")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    UIPasteboard.general.string = turn.displayText
                    didCopy = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.4))
                        didCopy = false
                    }
                } label: {
                    Label(didCopy ? "已复制" : "复制", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(didCopy ? palette.accent : palette.inkSecondary)
                }
                .buttonStyle(.plain)

                if isLastAssistant {
                    Button {
                        onRegenerate()
                    } label: {
                        Label("重试", systemImage: "arrow.clockwise")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isRequestRunning)
                }
            }
        }
    }
}
