import SwiftUI

/// Self-contained floating host that evaluates F1 ("养肥重开" 无剧透前情提要) on book open
/// without adding any `@State` bloat to `ReaderView`.
struct ReadingRecapFloatingHostView: View {
    let book: Book
    let chapters: [Chapter]
    let currentChapterIndex: Int
    let initialLastReadAt: Date?
    let palette: AppSkinPalette
    let hidden: Bool
    var onOpenAICompanion: ((String) -> Void)? = nil

    @State private var snapshot: ReadingRecapSnapshot?
    @State private var isExpanded = true
    @State private var isDismissed = false
    @State private var isRefiningAI = false
    @State private var aiErrorMessage: String?
    @State private var didEvaluateInitialOpen = false
    @State private var autoCollapseTask: Task<Void, Never>?

    var body: some View {
        Group {
            if !hidden, !isDismissed, let snapshot {
                VStack {
                    if isExpanded {
                        expandedCard(snapshot: snapshot)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    } else {
                        collapsedPill(snapshot: snapshot)
                            .transition(.scale(scale: 0.92).combined(with: .opacity))
                    }
                    Spacer()
                }
                .padding(.top, 52)
                .padding(.horizontal, 16)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.85), value: isExpanded)
        .animation(.easeInOut(duration: 0.2), value: isDismissed)
        .animation(AppMotion.gentle, value: hidden)
        .animation(AppMotion.snappy, value: snapshot != nil)
        .task {
            await evaluateIfNeeded()
        }
        .onDisappear {
            autoCollapseTask?.cancel()
        }
    }

    private func evaluateIfNeeded() async {
        guard !didEvaluateInitialOpen else { return }
        didEvaluateInitialOpen = true

        let effectiveLastReadAt = initialLastReadAt ?? book.lastReadAt
        let settings = ReadingRecapSettingsStore.shared
        guard ReadingRecapEngine.shouldTrigger(
            lastReadAt: effectiveLastReadAt,
            currentChapterIndex: currentChapterIndex,
            isEnabled: settings.isEnabled,
            thresholdDays: settings.thresholdDays
        ) else {
            return
        }

        if let cached = ReadingRecapDiskCache.load(bookID: book.id, currentChapterIndex: currentChapterIndex),
           (!cached.recentChapterTitles.isEmpty || !cached.keyCharacters.isEmpty || !cached.pendingForeshadowings.isEmpty) {
            snapshot = cached
            scheduleAutoCollapse()
            return
        }

        let ordered = chapters.sorted { $0.index < $1.index }
        let startPos = max(0, currentChapterIndex - 3)
        let endPos = min(currentChapterIndex, ordered.count)
        let descriptor = BookDescriptor(book: book)
        let sourceType = book.sourceType
        var slices: [ReadingRecapChapterSlice] = []
        if startPos < endPos {
            for pos in startPos..<endPos {
                let ch = ordered[pos]
                if let body = ch.cachedContent, !body.isEmpty {
                    slices.append(ReadingRecapChapterSlice(index: pos, title: ch.title, body: body))
                } else if sourceType == .localTXT {
                    if let body = try? await LocalTXTProvider().fetchContent(for: descriptor, chapter: ch.meta), !body.isEmpty {
                        slices.append(ReadingRecapChapterSlice(index: pos, title: ch.title, body: body))
                    }
                } else if sourceType == .localEPUB {
                    if let body = try? await LocalEPUBProvider().fetchContent(for: descriptor, chapter: ch.meta), !body.isEmpty {
                        slices.append(ReadingRecapChapterSlice(index: pos, title: ch.title, body: body))
                    }
                }
            }
        }
        guard !Task.isCancelled else { return }

        let knownChars = TTSMultiCharacterCastStore.shared.resolvedKnownCharacters(for: book.id)
        let codex = WorldbuildingCodexStore.shared.entries(for: book.id)
        let clues = ForeshadowingStore.shared.clues(for: book.id)
        let bms = book.sortedBookmarks.map { (chapterIndex: $0.chapterIndex, excerpt: $0.excerpt) }

        let built = ReadingRecapEngine.buildOfflineRecap(
            bookID: book.id,
            currentChapterIndex: currentChapterIndex,
            lastReadAt: effectiveLastReadAt,
            chapters: slices,
            knownCharacters: knownChars,
            codexEntries: codex,
            foreshadowings: clues,
            bookmarks: bms
        )
        if !built.recentChapterTitles.isEmpty || !built.keyCharacters.isEmpty || !built.pendingForeshadowings.isEmpty || built.recentBookmarkExcerpt != nil {
            ReadingRecapDiskCache.save(built)
            snapshot = built
            scheduleAutoCollapse()
        }
    }

    private func scheduleAutoCollapse() {
        autoCollapseTask?.cancel()
        autoCollapseTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled else { return }
            if isExpanded && !isRefiningAI {
                isExpanded = false
            }
        }
    }

    private func collapsedPill(snapshot: ReadingRecapSnapshot) -> some View {
        HStack(spacing: 6) {
            Button {
                isExpanded = true
                scheduleAutoCollapse()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    Text("睽违 \(snapshot.daysSinceLastRead) 天 · 前情提要")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            Button {
                isDismissed = true
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.inkMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭前情提要")
        }
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        .shadow(color: palette.shelfShadow, radius: 10, y: 4)
    }

    private func expandedCard(snapshot: ReadingRecapSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("睽违 \(snapshot.daysSinceLastRead) 天 · 无剧透前情提要")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("仅回溯第 \(currentChapterIndex) 章之前的已读进度")
                        .font(.caption2)
                        .foregroundStyle(palette.inkSecondary)
                }
                Spacer(minLength: 4)
                Button {
                    isDismissed = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭前情提要")
            }

            if let aiLines = snapshot.aiSummaryLines, !aiLines.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(aiLines.enumerated()), id: \.offset) { idx, line in
                        Text("\(idx + 1). \(line)")
                            .font(.caption)
                            .foregroundStyle(palette.inkPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if !snapshot.recentChapterTitles.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("最近读过：" + snapshot.recentChapterTitles.joined(separator: " › "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(2)
                    if let tail = snapshot.trailingExcerpts.last {
                        Text(tail)
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(3)
                    }
                }
            }

            if !snapshot.keyCharacters.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(snapshot.keyCharacters, id: \.self) { name in
                            Text(name)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(palette.accent.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }

            if !snapshot.pendingForeshadowings.isEmpty {
                Text("未收束伏笔：\(snapshot.pendingForeshadowings.first ?? "")")
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(2)
            }

            if !snapshot.codexHighlights.isEmpty {
                Text("设定速览：\(snapshot.codexHighlights.prefix(2).joined(separator: " · "))")
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(2)
            }

            if let bm = snapshot.recentBookmarkExcerpt {
                Text("最近书签：「\(bm)」")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }

            if let aiErrorMessage {
                Text(aiErrorMessage)
                    .font(.caption2)
                    .foregroundStyle(palette.destructiveInk)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                if AIReadingCompanionStore.shared.isConfigured && snapshot.aiSummaryLines == nil {
                    Button {
                        runAIRefine(snapshot)
                    } label: {
                        HStack(spacing: 5) {
                            if isRefiningAI {
                                ProgressView().controlSize(.mini).tint(palette.primaryButtonFg)
                            } else {
                                Image(systemName: "sparkles")
                                    .font(.caption2.weight(.semibold))
                            }
                            Text(isRefiningAI ? "提炼中…" : "AI 3句精炼")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(palette.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isRefiningAI)
                }

                if let onOpenAICompanion {
                    Button {
                        let seed: String = {
                            if let aiLines = snapshot.aiSummaryLines, !aiLines.isEmpty {
                                return "我隔了 \(snapshot.daysSinceLastRead) 天重读本书，结合这三条前情帮我接上主线与当前在场人物：" + aiLines.joined(separator: "；")
                            }
                            return "我隔了 \(snapshot.daysSinceLastRead) 天重读本书，请帮我用不剧透的方式接上剧情主线、当前悬念与在场人物。"
                        }()
                        isDismissed = true
                        onOpenAICompanion(seed)
                    } label: {
                        Label("伴读深聊", systemImage: "bubble.left.and.sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 44)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button("收起") {
                    isExpanded = false
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkSecondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 12)
        .frame(maxWidth: 460, alignment: .leading)
        .liquidGlassSurface(palette, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: palette.shelfShadow, radius: 14, y: 6)
    }

    private func runAIRefine(_ current: ReadingRecapSnapshot) {
        autoCollapseTask?.cancel()
        isRefiningAI = true
        aiErrorMessage = nil
        Task {
            do {
                let updated = try await ReadingRecapEngine.refineWithAI(
                    bookTitle: book.title,
                    snapshot: current
                )
                snapshot = updated
            } catch {
                aiErrorMessage = "AI 提炼失败：\(error.localizedDescription)"
            }
            isRefiningAI = false
        }
    }
}
