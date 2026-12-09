import AVKit
import SwiftData
import SwiftUI

/// Full-screen fused audiobook player combining:
/// - Default Cover Studio mode (Style 1): 3D Hardcover showcase + ambient study glow + live spoken excerpt
/// - Switchable Literary Desk mode (Style 2): synced scrolling chapter transcript with tap-any-paragraph jump
struct AudiobookPlayerView: View {
    enum StageMode: String, CaseIterable {
        case cover = "书封"
        case transcript = "文稿"
    }

    @Environment(\.colorScheme) var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(ThemeManager.self) var themeManager
    @Environment(TTSPlayer.self) var player
    @Environment(\.appPrivacyLocked) var appPrivacyLocked

    /// Optional callback invoked when the user taps "看原文" (e.g., open ReaderView from Bookshelf,
    /// or simply return to the underlying ReaderView when already reading).
    var onReadOriginal: (() -> Void)? = nil

    @State var stageMode: StageMode = .cover
    @State var isScrubbing = false
    @State var scrubbingValue: Double = 0
    @State var showSpeedSheet = false
    @State var showVoiceSheet = false
    @State var showTOCSheet = false
    @State var showAudioEnhancementsSheet = false
    @State var showAudioNotesSheet = false
    @State var showAudioCommentsSheet = false
    @State var draftNoteText = ""
    @State var showSourceSwitch = false
    @State var showParsingLogs = false
    @State var showPreviewShelfPrompt = false
    @State var uiBridge = LegadoUIBridge.shared

    @Namespace private var modeNamespace

    init(showAudioNotes: Bool = false, onReadOriginal: (() -> Void)? = nil) {
        self.onReadOriginal = onReadOriginal
        _showAudioNotesSheet = State(initialValue: showAudioNotes)
    }

    var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var paragraphCount: Int {
        max(1, player.paragraphs.count)
    }

    var displayedParagraphIndex: Int {
        if isScrubbing {
            return min(max(0, Int(scrubbingValue.rounded())), paragraphCount - 1)
        }
        return min(max(0, player.currentParagraphIndex), paragraphCount - 1)
    }

    var displayedPercent: Int {
        Int((Double(displayedParagraphIndex + 1) / Double(paragraphCount) * 100.0).rounded())
    }

    var body: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette)
                .ignoresSafeArea()

            if stageMode == .cover {
                RadialGradient(
                    colors: [
                        palette.accent.opacity(colorScheme == .dark ? 0.24 : 0.13),
                        palette.accent.opacity(colorScheme == .dark ? 0.10 : 0.05),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.28),
                    startRadius: 20,
                    endRadius: 320
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            VStack(spacing: 0) {
                topBar

                if let err = player.errorMessage {
                    errorBanner(err)
                } else if let notice = player.statusNotice {
                    noticeBanner(notice)
                }

                // Fused Middle Stage: Style 1 (Cover Studio) <-> Style 2 (Synced Transcript Desk)
                Group {
                    if stageMode == .cover || player.isAudioStreamMode {
                        coverStudioStage
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    } else {
                        transcriptDeskStage
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                bottomConsole
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: stageMode)
        .sheet(isPresented: $showSpeedSheet) {
            speedPickerSheet
                .presentationDetents([.height(250)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showVoiceSheet) {
            TTSEngineConfigView(isSheet: true)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showTOCSheet) {
            if !player.chapters.isEmpty {
                ReaderTOCView(
                    chapters: player.chapters,
                    currentChapterIndex: player.currentChapterIndex,
                    cachedIndicesOverride: player.isAudioStreamMode
                        ? Set(player.chapters.enumerated().compactMap { position, chapter in
                            player.cachedEpisodeIndices.contains(chapter.index) ? position : nil
                        }) : nil,
                    isAudioBook: player.isAudioStreamMode
                ) { targetIndex in
                    showTOCSheet = false
                    player.jumpToChapter(at: targetIndex)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
            }
        }
        .sheet(isPresented: $showAudioEnhancementsSheet) {
            audioEnhancementsSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showAudioNotesSheet) {
            audioNotesSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .sheet(isPresented: $showAudioCommentsSheet) {
            if let book = player.activeBook {
                let currentChapterURL: String? = player.chapters.indices.contains(player.currentChapterIndex)
                    ? player.chapters[player.currentChapterIndex].url
                    : nil
                AudiobookCommentsSheet(
                    bookTitle: book.title,
                    episodeTitle: player.currentChapterTitle,
                    bookURL: book.bookURL,
                    tocURL: book.tocURL,
                    chapterURL: currentChapterURL,
                    sourceIdentifier: book.sourceIdentifier
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
            }
        }
        .sheet(isPresented: $showSourceSwitch) {
            if let book = player.activeBook {
                SourceSwitchSheet(book: book, currentChapterTitle: player.currentChapterTitle, preserveAudio: true,
                                  onSourceSwitching: { player.prepareForAudioSourceSwitch() },
                                  onSourceSwitched: { player.reloadAudioAfterSourceSwitch() })
            }
        }
        .sheet(isPresented: $showParsingLogs) {
            parsingLogsSheet.presentationDetents([.medium, .large])
        }
        .alert("是否加入书架？", isPresented: $showPreviewShelfPrompt) {
            Button("加入书架") {
                if let book = player.activeBook {
                    player.previewAutoAdd.stop(clearAccumulatedFor: book.id)
                    BookshelfPreviewCoordinator.promoteToBookshelf(book, in: modelContext)
                }
                dismiss()
            }
            Button("不加入并退出", role: .destructive) {
                if let book = player.activeBook {
                    player.previewAutoAdd.stop(clearAccumulatedFor: book.id)
                    BookshelfPreviewCoordinator.discardPreviewBook(
                        book,
                        in: modelContext,
                        ttsPlayer: player,
                        themeManager: themeManager
                    )
                }
                dismiss()
            }
            Button("继续收听", role: .cancel) {}
        } message: {
            Text("是否将《\(player.activeBook?.title ?? "")》加入书架，保留当前听书进度？")
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 12) {
            if canSwitchAudioSource || !uiBridge.recentLogs.isEmpty { sourceRecoveryMenu }
            Button {
                if let book = player.activeBook, !book.isInBookshelf {
                    showPreviewShelfPrompt = true
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 36, height: 36)
                    .background(palette.cardElevated, in: Circle())
                    .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起到迷你播放器")

            Spacer()

            if player.isAudioStreamMode {
                HStack(spacing: 6) {
                    Image(systemName: "headphones")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text(player.activeBook?.sourceType == .localAudio ? "本地有声书" : "真人有声书")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(palette.cardElevated, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.6))

                Spacer()

                HStack(spacing: 8) {
                    AirPlayRoutePickerButton(
                        tintColor: UIColor(palette.inkPrimary),
                        activeTintColor: UIColor(palette.accent)
                    )
                    .frame(width: 34, height: 34)
                    .background(palette.cardElevated, in: Circle())
                    .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.6))
                    .accessibilityLabel("切换音频输出设备")

                    Button {
                        showAudioCommentsSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bubble.left.and.bubble.right.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("评论")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(palette.inkPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(palette.cardElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("听友评论")

                    Button {
                        showAudioNotesSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bookmark.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text(player.currentBookAudioNotes.isEmpty ? "笔记" : "\(player.currentBookAudioNotes.count)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                        }
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("声音时间点笔记")
                }
            } else {
                // Segmented Pill: Style 1 (书封) <-> Style 2 (文稿)
                HStack(spacing: 2) {
                    ForEach(StageMode.allCases, id: \.self) { mode in
                        let isSelected = (stageMode == mode)
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                stageMode = mode
                            }
                        } label: {
                            Text(mode.rawValue)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? palette.inkPrimary : palette.inkSecondary)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 6.5)
                                .background {
                                    if isSelected {
                                        Capsule()
                                            .fill(palette.cardSurface)
                                            .shadow(color: palette.shelfShadow.opacity(0.6), radius: 4, y: 2)
                                            .matchedGeometryEffect(id: "stageModePill", in: modeNamespace)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(palette.cardElevated, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.6))

                Spacer()

                Button {
                    if let onReadOriginal {
                        onReadOriginal()
                    } else {
                        dismiss()
                    }
                } label: {
                    Text("看原文")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("回到原文阅读")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func noticeBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.caption)
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(2)
            Spacer()
            Button {
                player.statusNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.inkMuted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .studyCard(palette, cornerRadius: 12)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption)
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(2)
            Spacer()
            if canSwitchAudioSource {
                Button("换源") { showSourceSwitch = true }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .disabled(player.isPrivacyLocked || appPrivacyLocked)
            }
            if !uiBridge.recentLogs.isEmpty {
                Button { showParsingLogs = true } label: {
                    Image(systemName: "text.magnifyingglass").foregroundStyle(palette.accent)
                }
                .accessibilityLabel("最近解析日志")
            }
            Button("重试") {
                player.jumpToChapter(at: player.currentChapterIndex)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.accent)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .studyCard(palette, cornerRadius: 14)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }
}

/// Native iOS AirPlay / Bluetooth / Speaker audio output route switcher (`AVRoutePickerView`).
private struct AirPlayRoutePickerButton: UIViewRepresentable {
    let tintColor: UIColor
    let activeTintColor: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
    }
}
