import PhotosUI
import SwiftUI
import UIKit
import Vision

// MARK: - Offline VisionKit / Vision OCR Engine (Feature 12)

enum PhysicalBookOCRService {
    /// Recognizes Chinese & English printed text from a physical book photo completely offline.
    static func recognizeText(from image: UIImage) async throws -> String {
        guard let cgImage = image.cgImage else { return "" }
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])

            let lines = (request.results ?? []).compactMap { obs in
                obs.topCandidates(1).first?.string
            }
            return lines.joined(separator: "\n")
        }.value
    }

    /// Extracts a clean 10–18 char anchor snippet from OCR text to search inside the e-book.
    static func extractAnchorQuery(from ocrText: String) -> String {
        let lines = ocrText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 8 }
        if let best = lines.max(by: { $0.count < $1.count }) {
            let clean = best.replacingOccurrences(of: " ", with: "")
            return String(clean.prefix(16))
        }
        return String(ocrText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(16))
    }
}

/// Physical Book OCR Bridge sheet: import a photo of a paper book page to either
/// (1) jump directly to the matching sentence/chapter in the current e-book (纸电进度同步), or
/// (2) save the recognized passage directly as an excerpt/note.
struct PhysicalBookBridgeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let bookTitle: String
    let onLocateTextInBook: (String) -> Void
    let onSaveAsQuoteNote: (String) -> Void

    @State private var selectedItem: PhotosPickerItem? = nil
    @State private var recognizedText: String = ""
    @State private var isRecognizing = false
    @State private var statusMessage: String? = nil

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("纸电进度同步与纸书摘录", systemImage: "camera.viewfinder")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("选取纸质书页面照片后，离线识别文字，可一键在《\(bookTitle)》中定位对应章节进度，或直接存入书摘笔记。")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .studyCard(palette, cornerRadius: 16)

                    let pickButtonTitle = isRecognizing ? "正在离线识别纸页文字…" : "从相册选择纸质书页面照片"
                    let pickFg = palette.primaryButtonFg
                    let pickBg = palette.accent
                    PhotosPicker(selection: $selectedItem, matching: .images) {
                        HStack(spacing: 8) {
                            Image(systemName: "photo.badge.plus")
                                .font(.subheadline.weight(.semibold))
                            Text(pickButtonTitle)
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(pickFg)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(pickBg, in: Capsule())
                    }
                    .disabled(isRecognizing)
                    .onChange(of: selectedItem) { _, newItem in
                        guard let newItem else { return }
                        Task {
                            isRecognizing = true
                            statusMessage = nil
                            defer { isRecognizing = false }
                            if let data = try? await newItem.loadTransferable(type: Data.self),
                               let uiImage = UIImage(data: data) {
                                do {
                                    let text = try await PhysicalBookOCRService.recognizeText(from: uiImage)
                                    recognizedText = text
                                    statusMessage = text.isEmpty ? "未识别到清晰文字，请尝试光线更充足的照片" : "已识别 \(text.count) 字，可自由编辑后定位或摘录"
                                } catch {
                                    statusMessage = "识别失败：\(error.localizedDescription)"
                                }
                            }
                        }
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                    }

                    if !recognizedText.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("识别结果（可删减保留目标金句）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)

                            TextEditor(text: $recognizedText)
                                .font(.bookSerif(size: 14.5))
                                .frame(minHeight: 150)
                                .padding(10)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                            HStack(spacing: 10) {
                                Button {
                                    let anchor = PhysicalBookOCRService.extractAnchorQuery(from: recognizedText)
                                    dismiss()
                                    onLocateTextInBook(anchor)
                                } label: {
                                    Label("书内定位续读", systemImage: "location.magnifyingglass")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.primaryButtonFg)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                        .background(palette.accent, in: Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    let trimmed = recognizedText.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !trimmed.isEmpty else { return }
                                    onSaveAsQuoteNote(trimmed)
                                    dismiss()
                                } label: {
                                    Label("存入本书摘录", systemImage: "bookmark.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                        .background(palette.accent.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(14)
                        .studyCard(palette, cornerRadius: 16)
                    }
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("纸书拍照接续 / OCR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
            }
        }
    }
}
