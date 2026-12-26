import NaturalLanguage
import SwiftUI

/// Single-point RSVP (Rapid Serial Visual Presentation) speed-reading sheet for skimming filler chapters
/// at 300–1200 characters/min with an Optimal Recognition Point (ORP) terracotta anchor.
struct RSVPSpeedReaderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let chapterTitle: String
    let chapterText: String
    let onExitAtCharOffset: (Int) -> Void

    @State private var store = ReadingEnhancementStore.shared
    @State private var chunks: [(text: String, charOffset: Int)] = []
    @State private var currentIndex: Int = 0
    @State private var isPlaying: Bool = false
    @State private var playTask: Task<Void, Never>? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text(chapterTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
                    .padding(.top, 8)

                Spacer()

                // ORP Focal Display Box
                VStack(spacing: 14) {
                    Rectangle()
                        .fill(palette.accent.opacity(0.45))
                        .frame(width: 2, height: 14)

                    orpHighlightedText(chunks.indices.contains(currentIndex) ? chunks[currentIndex].text : "准备就绪")
                        .font(.bookSerif(size: 38, weight: .bold))
                        .frame(maxWidth: .infinity, minHeight: 74)
                        .contentTransition(.numericText())

                    Rectangle()
                        .fill(palette.accent.opacity(0.45))
                        .frame(width: 2, height: 14)
                }
                .padding(.vertical, 24)
                .padding(.horizontal, 16)
                .studyCard(palette, cornerRadius: 22)
                .padding(.horizontal, 20)
                .onTapGesture {
                    togglePlayback()
                }

                // Progress bar
                VStack(spacing: 6) {
                    ProgressView(value: chunks.isEmpty ? 0 : Double(currentIndex + 1) / Double(chunks.count))
                        .tint(palette.accent)
                    HStack {
                        Text("\(min(currentIndex + 1, chunks.count)) / \(chunks.count) 词块")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                        Spacer()
                        Text("\(store.rsvpWordsPerMinute) 字/分")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(palette.accent)
                    }
                }
                .padding(.horizontal, 24)

                Spacer()

                // Controls
                VStack(spacing: 16) {
                    HStack(spacing: 10) {
                        Text("慢")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                        Slider(
                            value: Binding(
                                get: { Double(store.rsvpWordsPerMinute) },
                                set: { store.rsvpWordsPerMinute = Int($0) }
                            ),
                            in: 240...1200,
                            step: 40
                        )
                        .tint(palette.accent)
                        Text("快")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(.horizontal, 24)

                    HStack(spacing: 28) {
                        Button {
                            currentIndex = max(0, currentIndex - 12)
                        } label: {
                            Image(systemName: "gobackward.10")
                                .font(.title2)
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 52, height: 52)
                                .background(palette.cardElevated, in: Circle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            togglePlayback()
                        } label: {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.title2.weight(.bold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .frame(width: 68, height: 68)
                                .background(palette.accent, in: Circle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            currentIndex = min(max(0, chunks.count - 1), currentIndex + 12)
                        } label: {
                            Image(systemName: "goforward.10")
                                .font(.title2)
                                .foregroundStyle(palette.inkPrimary)
                                .frame(width: 52, height: 52)
                                .background(palette.cardElevated, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        stopPlayback()
                        let offset = chunks.indices.contains(currentIndex) ? chunks[currentIndex].charOffset : 0
                        onExitAtCharOffset(offset)
                        dismiss()
                    } label: {
                        Text("停在这里，回到正文精读")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 20)
            }
            .studyCanvas(palette)
            .navigationTitle("RSVP 闪读速览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        stopPlayback()
                        dismiss()
                    }
                    .foregroundStyle(palette.inkSecondary)
                }
            }
            .onAppear {
                chunks = Self.tokenizeForRSVP(chapterText)
            }
            .onDisappear {
                stopPlayback()
            }
        }
    }

    private func orpHighlightedText(_ word: String) -> Text {
        let chars = Array(word)
        guard !chars.isEmpty else { return Text("") }
        let pivot = chars.count <= 2 ? 0 : (chars.count <= 5 ? 1 : 2)
        let prefix = String(chars[0..<pivot])
        let focus = String(chars[pivot])
        let suffix = pivot + 1 < chars.count ? String(chars[(pivot + 1)...]) : ""
        let prefixText = Text(prefix).foregroundStyle(palette.inkPrimary)
        let focusText = Text(focus).foregroundStyle(palette.accent)
        let suffixText = Text(suffix).foregroundStyle(palette.inkPrimary)
        return Text("\(prefixText)\(focusText)\(suffixText)")
    }

    private func togglePlayback() {
        if isPlaying {
            stopPlayback()
        } else {
            startPlayback()
        }
    }

    private func startPlayback() {
        guard !chunks.isEmpty else { return }
        if currentIndex >= chunks.count - 1 {
            currentIndex = 0
        }
        isPlaying = true
        playTask?.cancel()
        playTask = Task { @MainActor in
            while !Task.isCancelled && isPlaying {
                guard chunks.indices.contains(currentIndex) else {
                    isPlaying = false
                    break
                }
                let word = chunks[currentIndex].text
                let charsPerSec = max(Double(store.rsvpWordsPerMinute) / 60.0, 2.0)
                let baseDelay = max(0.06, Double(max(word.count, 2)) / charsPerSec)
                let punctuationPause: Double = word.last.map { "。！？；…".contains($0) ? 0.14 : ("，、：".contains($0) ? 0.06 : 0) } ?? 0
                try? await Task.sleep(for: .milliseconds(Int((baseDelay + punctuationPause) * 1000)))
                guard !Task.isCancelled && isPlaying else { break }
                if currentIndex + 1 < chunks.count {
                    currentIndex += 1
                } else {
                    isPlaying = false
                }
            }
        }
    }

    private func stopPlayback() {
        isPlaying = false
        playTask?.cancel()
        playTask = nil
    }

    private static func tokenizeForRSVP(_ text: String) -> [(text: String, charOffset: Int)] {
        guard !text.isEmpty else { return [] }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var result: [(String, Int)] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { return true }
            let offset = text.distance(from: text.startIndex, to: range.lowerBound)
            if token.count > 6 {
                // Split overly long CJK phrases into 3-4 char glanceable beats
                let chars = Array(token)
                var i = 0
                while i < chars.count {
                    let end = min(i + 4, chars.count)
                    result.append((String(chars[i..<end]), offset + i))
                    i = end
                }
            } else {
                result.append((token, offset))
            }
            return true
        }
        return result
    }
}
