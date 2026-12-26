import AVFoundation
import CoreGraphics
import Foundation
import NaturalLanguage
import Observation
import SwiftData
import SwiftUI
import UIKit

/// Orchestrates "有声漫剧模式" (Motion Comic Drama Mode):
/// combines `MangaGuidedViewDetector` panel rects + `MangaBubbleTranslator` OCR dialogue + TTS voice playback
/// with smooth automatic panel advancement.
@Observable
@MainActor
final class MangaMotionDramaEngine: NSObject {
    var isActive = false
    var isPaused = false
    var isSpeaking = false
    var currentCaption = ""
    var autoAdvance = true
    var silentPanelHoldSeconds: Double = 2.6

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var pendingUtterances: [String] = []
    @ObservationIgnored private var silentHoldTask: Task<Void, Never>?
    @ObservationIgnored private var ocrFetchTask: Task<Void, Never>?
    @ObservationIgnored private var onAdvancePanel: (() -> Void)?
    @ObservationIgnored private var playEpoch: UInt64 = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: - Pure Nonisolated Bubble-to-Panel Matching (Testable)

    /// Matches OCR/translated speech bubbles inside `panelRect` and sorts them in natural manga reading order.
    nonisolated static func matchBubbles(
        in panelRect: CGRect,
        from bubbles: [MangaTranslatedBubble],
        rightToLeft: Bool
    ) -> [MangaTranslatedBubble] {
        let expanded = panelRect.insetBy(dx: -0.02, dy: -0.02)
        let hits = bubbles.filter { bubble in
            let rect = bubble.normalizedRect
            let center = CGPoint(x: rect.midX, y: rect.midY)
            if expanded.contains(center) { return true }
            let inter = expanded.intersection(rect)
            guard !inter.isNull, rect.width * rect.height > 0 else { return false }
            return (inter.width * inter.height) / (rect.width * rect.height) >= 0.30
        }
        return hits.sorted { lhs, rhs in
            // Quantize into discrete 12%-height row bands to guarantee strict weak ordering (transitivity)
            let lhsBand = Int((lhs.normalizedRect.midY / 0.12).rounded(.down))
            let rhsBand = Int((rhs.normalizedRect.midY / 0.12).rounded(.down))
            if lhsBand != rhsBand {
                return lhsBand < rhsBand
            }
            if lhs.normalizedRect.midX != rhs.normalizedRect.midX {
                return rightToLeft
                    ? lhs.normalizedRect.midX > rhs.normalizedRect.midX
                    : lhs.normalizedRect.midX < rhs.normalizedRect.midX
            }
            return lhs.normalizedRect.minY < rhs.normalizedRect.minY
        }
    }

    // MARK: - Playback Lifecycle

    func activate(onAdvancePanel: @escaping () -> Void) {
        self.onAdvancePanel = onAdvancePanel
        self.isActive = true
        self.isPaused = false
    }

    func playPanel(
        image: UIImage,
        cacheKey: String,
        panelRect: CGRect,
        rightToLeft: Bool
    ) {
        guard isActive else { return }
        stopCurrentSpeechOnly()
        playEpoch &+= 1
        let epoch = playEpoch
        currentCaption = "正在识别分镜对白…"

        let translator = MangaBubbleTranslatorStore.shared
        ocrFetchTask = Task { [weak self] in
            guard let self else { return }
            if translator.bubbles(for: cacheKey) == nil {
                await translator.ensureTranslation(for: image, cacheKey: cacheKey)
            }
            guard !Task.isCancelled, self.isActive, self.playEpoch == epoch else { return }
            let allBubbles = translator.bubbles(for: cacheKey) ?? []
            let matched = Self.matchBubbles(in: panelRect, from: allBubbles, rightToLeft: rightToLeft)
            let lines = matched.map { b -> String in
                let tr = b.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
                return tr.isEmpty ? b.sourceText.trimmingCharacters(in: .whitespacesAndNewlines) : tr
            }.filter { !$0.isEmpty }

            guard !self.isPaused else {
                self.pendingUtterances = lines
                self.currentCaption = lines.first ?? "（无对白分镜）"
                return
            }

            if lines.isEmpty {
                self.currentCaption = "（画面分镜 · 自动运镜中）"
                self.scheduleSilentPanelAdvance(epoch: epoch)
            } else {
                self.pendingUtterances = lines
                self.speakNextUtterance(epoch: epoch)
            }
        }
    }

    func togglePause() {
        guard isActive else { return }
        if isPaused {
            isPaused = false
            if synthesizer.isPaused {
                synthesizer.continueSpeaking()
                isSpeaking = true
            } else if !pendingUtterances.isEmpty {
                speakNextUtterance(epoch: playEpoch)
            } else {
                scheduleSilentPanelAdvance(epoch: playEpoch)
            }
        } else {
            isPaused = true
            silentHoldTask?.cancel()
            if synthesizer.isSpeaking {
                synthesizer.pauseSpeaking(at: .immediate)
            }
            isSpeaking = false
        }
    }

    func stop() {
        isActive = false
        isPaused = false
        stopCurrentSpeechOnly()
        currentCaption = ""
        onAdvancePanel = nil
    }

    private func stopCurrentSpeechOnly() {
        ocrFetchTask?.cancel()
        ocrFetchTask = nil
        silentHoldTask?.cancel()
        silentHoldTask = nil
        pendingUtterances.removeAll()
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    private func speakNextUtterance(epoch: UInt64) {
        guard isActive, !isPaused, playEpoch == epoch else { return }
        guard !pendingUtterances.isEmpty else {
            isSpeaking = false
            if autoAdvance {
                scheduleSilentPanelAdvance(epoch: epoch, delay: 0.55)
            }
            return
        }
        let line = pendingUtterances.removeFirst()
        currentCaption = line

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)

        let utterance = AVSpeechUtterance(string: line)
        let lang = NLLanguageRecognizer.dominantLanguage(for: line)
        let voiceLang: String
        switch lang {
        case .japanese: voiceLang = "ja-JP"
        case .english: voiceLang = "en-US"
        case .korean: voiceLang = "ko-KR"
        default: voiceLang = "zh-CN"
        }
        utterance.voice = AVSpeechSynthesisVoice(language: voiceLang)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.06
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    private func scheduleSilentPanelAdvance(epoch: UInt64, delay: Double? = nil) {
        silentHoldTask?.cancel()
        guard autoAdvance, isActive, !isPaused else { return }
        let wait = delay ?? silentPanelHoldSeconds
        silentHoldTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(wait * 1000)))
            guard !Task.isCancelled, let self, self.isActive, !self.isPaused, self.playEpoch == epoch else { return }
            self.onAdvancePanel?()
        }
    }
}

extension MangaMotionDramaEngine: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.isActive, !self.isPaused else { return }
            self.speakNextUtterance(epoch: self.playEpoch)
        }
    }
}

// MARK: - Manga Panel Cropping, Border Trimming, Vertical Stitching & Study Note Persistence

enum MangaPanelExcerptService {
    nonisolated static func excerptDirectory(root: URL? = nil) -> URL {
        let base = root ?? (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory)
        return base
            .appendingPathComponent("NovelReader", isDirectory: true)
            .appendingPathComponent("MangaExcerpts", isDirectory: true)
    }

    /// Crops a normalized `[0, 1]` panel rect from a manga page `UIImage`.
    nonisolated static func cropPanel(from image: UIImage, normalizedRect: CGRect) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        let pixelRect = CGRect(
            x: max(0, min(w - 1, normalizedRect.minX * w)),
            y: max(0, min(h - 1, normalizedRect.minY * h)),
            width: max(1, min(w, normalizedRect.width * w)),
            height: max(1, min(h, normalizedRect.height * h))
        ).integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard !pixelRect.isEmpty, let cropped = cgImage.cropping(to: pixelRect) else { return nil }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }

    /// Automatically trims uniform black/white scanner margins from a manga page or cropped panel.
    nonisolated static func trimUniformMargins(from image: UIImage, tolerance: Int = 22) -> UIImage {
        guard let cgImage = image.cgImage else { return image }
        let w = cgImage.width
        let h = cgImage.height
        guard w >= 40, h >= 40 else { return image }

        let probeW = min(160, w)
        let probeH = max(32, min(240, Int((Double(probeW) * Double(h) / Double(w)).rounded())))
        var gray = [UInt8](repeating: 255, count: probeW * probeH)
        let cs = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &gray,
            width: probeW,
            height: probeH,
            bitsPerComponent: 8,
            bytesPerRow: probeW,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return image }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: probeW, height: probeH))

        // Estimate background luminance from corners
        let cornerLuma = (Int(gray[0]) + Int(gray[probeW - 1]) + Int(gray[(probeH - 1) * probeW]) + Int(gray[probeH * probeW - 1])) / 4

        func rowIsUniform(_ y: Int) -> Bool {
            var matches = 0
            let row = y * probeW
            for x in 0..<probeW where abs(Int(gray[row + x]) - cornerLuma) <= tolerance {
                matches += 1
            }
            return Double(matches) / Double(probeW) >= 0.96
        }

        func colIsUniform(_ x: Int, top: Int, bottom: Int) -> Bool {
            let span = max(1, bottom - top + 1)
            var matches = 0
            for y in top...bottom where abs(Int(gray[y * probeW + x]) - cornerLuma) <= tolerance {
                matches += 1
            }
            return Double(matches) / Double(span) >= 0.96
        }

        var top = 0
        while top < probeH / 3 && rowIsUniform(top) { top += 1 }
        var bottom = probeH - 1
        while bottom > (probeH * 2) / 3 && rowIsUniform(bottom) { bottom -= 1 }
        var left = 0
        while left < probeW / 3 && colIsUniform(left, top: top, bottom: bottom) { left += 1 }
        var right = probeW - 1
        while right > (probeW * 2) / 3 && colIsUniform(right, top: top, bottom: bottom) { right -= 1 }

        guard top > 0 || bottom < probeH - 1 || left > 0 || right < probeW - 1 else { return image }
        let norm = CGRect(
            x: CGFloat(left) / CGFloat(probeW),
            y: CGFloat(top) / CGFloat(probeH),
            width: CGFloat(right - left + 1) / CGFloat(probeW),
            height: CGFloat(bottom - top + 1) / CGFloat(probeH)
        )
        return cropPanel(from: image, normalizedRect: norm) ?? image
    }

    /// Stitches 1...N selected manga panels into a clean vertical collage strip.
    nonisolated static func stitchVertically(
        _ images: [UIImage],
        spacing: CGFloat = 14,
        padding: CGFloat = 16,
        canvasColor: UIColor = .systemBackground
    ) -> UIImage? {
        guard !images.isEmpty else { return nil }
        if images.count == 1 { return images[0] }
        let targetWidth = min(1400, max(600, images.map(\.size.width).max() ?? 900))
        let scaledHeights = images.map { img -> CGFloat in
            let aspect = img.size.height / max(1, img.size.width)
            return (targetWidth * aspect).rounded()
        }
        let totalHeight = padding * 2 + scaledHeights.reduce(0, +) + spacing * CGFloat(images.count - 1)
        let canvasSize = CGSize(width: targetWidth + padding * 2, height: totalHeight)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        return renderer.image { ctx in
            canvasColor.setFill()
            ctx.fill(CGRect(origin: .zero, size: canvasSize))
            var y = padding
            for (img, h) in zip(images, scaledHeights) {
                img.draw(in: CGRect(x: padding, y: y, width: targetWidth, height: h))
                y += h + spacing
            }
        }
    }

    /// Persists the manga panel strip to disk and creates a `LocalReaderNote` in the Study Notes library.
    @MainActor
    @discardableResult
    static func saveExcerptToStudy(
        image: UIImage,
        book: Book,
        chapterIndex: Int,
        chapterTitle: String,
        pageIndex: Int,
        caption: String,
        modelContext: ModelContext,
        root: URL? = nil
    ) -> (note: LocalReaderNote, imageURL: URL)? {
        guard let jpegData = image.jpegData(compressionQuality: 0.88) else { return nil }
        let note = LocalReaderNote(
            bookID: book.id,
            chapterIndex: chapterIndex,
            paragraphIndex: pageIndex,
            paragraphExcerpt: "[漫画分镜摘录 · 第 \(pageIndex + 1) 页]",
            content: caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "《\(book.title)》\(chapterTitle) 第 \(pageIndex + 1) 页名场面分镜"
                : caption.trimmingCharacters(in: .whitespacesAndNewlines),
            bookTitle: book.title,
            chapterTitle: chapterTitle
        )
        let dir = excerptDirectory(root: root)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent("\(note.id.uuidString).jpg")
        do {
            try jpegData.write(to: fileURL, options: .atomic)
            modelContext.insert(note)
            try? modelContext.save()
            return (note, fileURL)
        } catch {
            return nil
        }
    }
}

// MARK: - Motion Drama Floating Bar & Panel Excerpt Sheet

struct MangaMotionDramaControlPill: View {
    let engine: MangaMotionDramaEngine
    let panelIndex: Int
    let panelCount: Int
    let palette: AppSkinPalette
    let onNextPanel: () -> Void
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if !engine.currentCaption.isEmpty {
                Text(engine.currentCaption)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.horizontal, 16)
            }

            HStack(spacing: 10) {
                Button {
                    engine.togglePause()
                } label: {
                    Image(systemName: engine.isPaused ? "play.fill" : "pause.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(width: 44, height: 44)
                        .background(palette.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(engine.isPaused ? "继续漫剧配音" : "暂停漫剧配音")

                VStack(alignment: .leading, spacing: 1) {
                    Text("有声漫剧模式")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.accent)
                    Text("分镜 \(panelIndex + 1)/\(max(1, panelCount))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkSecondary)
                }

                Spacer(minLength: 6)

                Button(action: onNextPanel) {
                    Image(systemName: "forward.end.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.inkPrimary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一格分镜")

                Button(action: onStop) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("退出漫剧模式")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .liquidGlassSurface(palette, in: Capsule())
            .padding(.horizontal, 18)
        }
    }
}

struct MangaPanelExcerptSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let pageImage: UIImage
    let detectedPanels: [CGRect]
    let book: Book
    let chapterIndex: Int
    let chapterTitle: String
    let pageIndex: Int
    let palette: AppSkinPalette
    let onSaved: (String) -> Void

    @State private var selectedPanelIndices: Set<Int> = []
    @State private var autoTrimMargins = true
    @State private var noteText = ""
    @State private var shareImage: UIImage?
    @State private var cachedPreviewImage: UIImage?

    private nonisolated static func renderCompositePreview(
        pageImage: UIImage,
        detectedPanels: [CGRect],
        selectedIndices: [Int],
        autoTrim: Bool
    ) -> UIImage {
        let baseImages: [UIImage]
        if selectedIndices.isEmpty {
            baseImages = [pageImage]
        } else {
            baseImages = selectedIndices.compactMap { idx -> UIImage? in
                guard detectedPanels.indices.contains(idx) else { return nil }
                return MangaPanelExcerptService.cropPanel(from: pageImage, normalizedRect: detectedPanels[idx])
            }
        }
        let processed = autoTrim
            ? baseImages.map { MangaPanelExcerptService.trimUniformMargins(from: $0) }
            : baseImages
        return MangaPanelExcerptService.stitchVertically(processed) ?? pageImage
    }

    private var previewImage: UIImage {
        cachedPreviewImage ?? pageImage
    }

    private var previewRenderKey: String {
        "\(selectedPanelIndices.sorted())-\(autoTrimMargins)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Image(uiImage: previewImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 290)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .studyCard(palette, cornerRadius: 16)
                        .task(id: previewRenderKey) {
                            let base = pageImage
                            let panels = detectedPanels
                            let indices = selectedPanelIndices.sorted()
                            let trim = autoTrimMargins
                            let rendered = await Task.detached(priority: .userInitiated) {
                                Self.renderCompositePreview(
                                    pageImage: base,
                                    detectedPanels: panels,
                                    selectedIndices: indices,
                                    autoTrim: trim
                                )
                            }.value
                            if !Task.isCancelled {
                                cachedPreviewImage = rendered
                            }
                        }

                    if !detectedPanels.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("点选分镜拼长图（不选则保留整页）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Array(detectedPanels.indices), id: \.self) { idx in
                                        let picked = selectedPanelIndices.contains(idx)
                                        Button {
                                            if picked { selectedPanelIndices.remove(idx) } else { selectedPanelIndices.insert(idx) }
                                        } label: {
                                            Text("第 \(idx + 1) 格")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(picked ? palette.primaryButtonFg : palette.inkPrimary)
                                                .padding(.horizontal, 12)
                                                .frame(minHeight: 44)
                                                .background(picked ? palette.accent : palette.cardElevated, in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }

                    Toggle("自动裁切扫描黑边/白边", isOn: $autoTrimMargins)
                        .font(.subheadline)
                        .tint(palette.accent)
                        .padding(12)
                        .studyCard(palette, cornerRadius: 14)

                    TextField("写一句名场面感悟或吐槽（可选）…", text: $noteText, axis: .vertical)
                        .lineLimit(2...4)
                        .font(.subheadline)
                        .padding(12)
                        .studyCard(palette, cornerRadius: 14)

                    HStack(spacing: 10) {
                        Button {
                            shareImage = previewImage
                        } label: {
                            Label("分享 / 存相册", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            if MangaPanelExcerptService.saveExcerptToStudy(
                                image: previewImage,
                                book: book,
                                chapterIndex: chapterIndex,
                                chapterTitle: chapterTitle,
                                pageIndex: pageIndex,
                                caption: noteText,
                                modelContext: modelContext
                            ) != nil {
                                onSaved("已将漫画名场面分镜摘录入书房手帐")
                                dismiss()
                            }
                        } label: {
                            Label("摘录入书房", systemImage: "highlighter")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("漫画名场面分镜摘录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .sheet(isPresented: Binding(
                get: { shareImage != nil },
                set: { if !$0 { shareImage = nil } }
            )) {
                if let img = shareImage {
                    NotesActivityShareSheet(items: [img])
                }
            }
        }
    }
}
