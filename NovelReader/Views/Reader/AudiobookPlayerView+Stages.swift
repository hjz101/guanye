import SwiftUI

extension AudiobookPlayerView {
    // MARK: - Stage 1 (Default): Cover Studio

    var coverStudioStage: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 10)

            // Hardcover Book Showcase (tapping flips straight into Synced Transcript)
            ZStack {
                if let book = player.activeBook {
                    HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 12)
                        .frame(width: 192, height: 256)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(palette.cardSurface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(palette.cardBorder, lineWidth: 1)
                            )
                        VStack(spacing: 12) {
                            Image(systemName: "headphones")
                                .font(.system(size: 42))
                                .foregroundStyle(palette.accent)
                            Text(player.currentBookTitle.isEmpty ? "观页听书" : player.currentBookTitle)
                                .font(.bookSerif(size: 18, weight: .bold))
                                .foregroundStyle(palette.inkPrimary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 16)
                        }
                    }
                    .frame(width: 192, height: 256)
                }
            }
            .scaleEffect(player.isPlaying ? 1.0 : 0.94)
            .animation(.spring(response: 0.42, dampingFraction: 0.78), value: player.isPlaying)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    if player.isAudioStreamMode {
                        audioPage = .comments
                    } else {
                        stageMode = .transcript
                    }
                }
            }
            .accessibilityHint(player.isAudioStreamMode ? "轻点书封或左滑查看听友评论" : "轻点书封切换到同步文稿视图")

            Spacer(minLength: 18)

            // Book & Chapter Titles
            VStack(spacing: 5) {
                Text(player.currentBookTitle.isEmpty ? "正在朗读" : player.currentBookTitle)
                    .font(.bookSerif(size: 22, weight: .bold))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)

                Text(player.currentChapterTitle.isEmpty ? "当前章节" : player.currentChapterTitle)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 24)

            // Live Spoken Excerpt Card (TTS -> Synced Transcript; Real Audiobook -> Swipe-left Comments)
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    if player.isAudioStreamMode {
                        audioPage = .comments
                    } else {
                        stageMode = .transcript
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    TTSWaveformView(isPlaying: player.isPlaying && audiobookTOCSnapshot == nil, color: palette.accent, height: 14)

                    Text(
                        player.isLoadingChapter
                            ? "正在加载章节内容..."
                            : (player.isAudioStreamMode
                               ? (player.currentChapterTitle.isEmpty ? "左滑查看本集与专辑听友评论" : player.currentChapterTitle)
                               : (player.currentExcerpt.isEmpty ? "准备开始朗读..." : player.currentExcerpt))
                    )
                    .font(.bookSerif(size: 14, weight: .regular))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                    Spacer(minLength: 4)

                    HStack(spacing: 2) {
                        Text(player.isAudioStreamMode ? "左滑看评" : "文稿")
                            .font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(palette.accent)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .studyCard(palette, cornerRadius: 16)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 22)
            .padding(.top, 18)

            Spacer(minLength: 10)
        }
    }

    // MARK: - Stage 2 (Switchable): Literary Synced Transcript Desk

    var transcriptDeskStage: some View {
        VStack(spacing: 10) {
            // Compact Book Header (tap to return to Cover Studio)
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    stageMode = .cover
                }
            } label: {
                HStack(spacing: 11) {
                    if let book = player.activeBook {
                        HardcoverBookView(book: book, showBellyBand: false, cornerRadius: 5)
                            .frame(width: 34, height: 46)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.currentBookTitle.isEmpty ? "正在朗读" : player.currentBookTitle)
                            .font(.bookSerif(size: 15, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Text(player.currentChapterTitle)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        Text(player.formattedRate)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                        Text("·")
                        Text(player.selectedVoiceDisplayName)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .foregroundStyle(palette.inkSecondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(palette.cardElevated, in: Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .studyCard(palette, cornerRadius: 16)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.top, 4)

            // Synced Paragraph Stream (Tap ANY paragraph to speak from there!)
            if player.paragraphs.isEmpty {
                VStack(spacing: 10) {
                    if player.isLoadingChapter {
                        ProgressView()
                            .tint(palette.accent)
                        Text("正在加载本章文稿...")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkSecondary)
                    } else {
                        Text("当前章节暂无可展示文稿")
                            .font(.subheadline)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("轻点任意段落可从该段起播")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                Spacer()
                                let totalParagraphs = max(1, player.paragraphs.count)
                                let currentPara = min(max(0, player.currentParagraphIndex), totalParagraphs - 1)
                                Text("第 \(currentPara + 1) / \(totalParagraphs) 段")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                            }
                            .padding(.horizontal, 6)
                            .padding(.bottom, 4)

                            ForEach(Array(player.paragraphs.enumerated()), id: \.offset) { idx, para in
                                let isCurrent = (idx == player.currentParagraphIndex)
                                Button {
                                    player.jumpToParagraph(idx)
                                } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                                            .fill(isCurrent ? palette.accent : Color.clear)
                                            .frame(width: 3)
                                            .padding(.vertical, 2)

                                        Text(para)
                                            .font(.bookSerif(
                                                size: isCurrent ? 17.5 : 15,
                                                weight: isCurrent ? .semibold : .regular
                                            ))
                                            .foregroundStyle(isCurrent ? palette.inkPrimary : palette.inkMuted)
                                            .lineSpacing(isCurrent ? 7 : 5)
                                            .multilineTextAlignment(.leading)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, isCurrent ? 12 : 8)
                                    .background {
                                        if isCurrent {
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .fill(palette.cardSurface)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                        .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
                                                )
                                                .shadow(color: palette.shelfShadow.opacity(0.45), radius: 8, y: 3)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                    }
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(player.currentParagraphIndex, anchor: .center)
                            }
                        }
                    }
                    .onChange(of: player.currentParagraphIndex) { _, newIdx in
                        withAnimation(.easeInOut(duration: 0.28)) {
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    }
                }
            }
        }
    }
}
