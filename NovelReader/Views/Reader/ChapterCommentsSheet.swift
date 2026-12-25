import SwiftUI
import WebKit

/// Native bottom sheet for Paragraph Comments (段评), God Comments (神评),
/// Chapter Comments (本章说/章评), and user's personal local paragraph/chapter notes.
struct ChapterCommentsSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    let chapterTitle: String
    let anchorID: String
    let sourceKey: String?
    let chapterGodHighlights: [CommentAnchor]
    let localNotes: [LocalNoteRow]
    let onAddLocalNote: (String) -> Void
    let onDeleteLocalNote: (UUID) -> Void

    struct LocalNoteRow: Identifiable, Sendable {
        let id: UUID
        let content: String
        let paragraphExcerpt: String
        let createdAt: Date
    }

    private var anchor: CommentAnchor? {
        commentAnchorProvider(anchorID)
    }
    let commentAnchorProvider: (String) -> CommentAnchor?

    @State private var selectedTab: CommentTab = .remote
    @State private var draftNote: String = ""
    @State private var likedIDs: Set<String> = []
    @State private var webReloadToken = UUID()

    private enum CommentTab: String, CaseIterable, Identifiable {
        case remote = "书源评论"
        case notes = "我的批注"
        var id: String { rawValue }
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var hasRemoteURL: Bool {
        if let url = anchor?.remoteURL, !url.isEmpty { return true }
        return false
    }

    private var headerSubtitle: String {
        if let paragraphIndex = anchor?.paragraphIndex, paragraphIndex >= 0 {
            return "\(chapterTitle) · 第 \(paragraphIndex + 1) 段"
        }
        return chapterTitle
    }

    private var godItems: [ChapterCommentItem] {
        anchor?.nativeComments.filter(\.isGodComment) ?? []
    }

    private var regularItems: [ChapterCommentItem] {
        anchor?.nativeComments.filter { !$0.isGodComment } ?? []
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if hasRemoteURL {
                    Picker("视图", selection: $selectedTab) {
                        ForEach(CommentTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                if hasRemoteURL && selectedTab == .remote, let urlString = anchor?.remoteURL {
                    RemoteCommentWebView(urlString: urlString, sourceKey: sourceKey, reloadToken: webReloadToken)
                        .ignoresSafeArea(edges: .bottom)
                        .transition(.opacity)
                } else {
                    nativeContentView
                        .transition(.opacity)
                }
            }
            .animation(AppMotion.snappy, value: selectedTab)
            .studyCanvas(palette)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(anchor?.title ?? "评论")
                            .font(.bookSerif(size: 17, weight: .bold))
                            .foregroundStyle(palette.inkPrimary)
                        Text(headerSubtitle)
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if hasRemoteURL && selectedTab == .remote {
                        Button {
                            webReloadToken = UUID()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(palette.inkSecondary)
                        }
                        .accessibilityLabel("刷新书源评论")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Native Comments & Personal Notes

    private var nativeContentView: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if !(anchor?.previewText.isEmpty ?? true) && anchor?.kind != .chapter {
                        excerptCard
                    }

                    if !godItems.isEmpty {
                        sectionHeader(title: "神评置顶", count: godItems.count, isAccent: true)
                        ForEach(godItems) { item in
                            commentCard(item, highlightGod: true)
                        }
                    } else if anchor?.kind == .chapter && !chapterGodHighlights.isEmpty {
                        sectionHeader(title: "本章精选神评", count: chapterGodHighlights.count, isAccent: true)
                        ForEach(chapterGodHighlights) { god in
                            godHighlightRow(god)
                        }
                    }

                    if !regularItems.isEmpty {
                        sectionHeader(title: anchor?.kind == .chapter ? "本章热评" : "读者段评", count: regularItems.count, isAccent: false)
                        ForEach(regularItems) { item in
                            commentCard(item, highlightGod: false)
                        }
                    }

                    sectionHeader(
                        title: anchor?.kind == .chapter ? "我的本章书评" : "我的段评批注",
                        count: localNotes.count,
                        isAccent: false
                    )

                    if localNotes.isEmpty {
                        emptyNotesCard
                            .transition(.opacity)
                    } else {
                        ForEach(localNotes) { note in
                            localNoteCard(note)
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        }
                    }
                }
                .animation(AppMotion.snappy, value: localNotes.count)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }

            composerBar
        }
    }

    private var excerptCard: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(palette.accent)
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 4) {
                Text(anchor?.kind == .godComment ? "精选神评" : "原文摘录")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                Text(anchor?.previewText ?? "")
                    .font(.subheadline)
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16, elevated: true)
    }

    private func sectionHeader(title: String, count: Int, isAccent: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.bookSerif(size: 16, weight: .bold))
                .foregroundStyle(isAccent ? palette.accent : palette.inkPrimary)
            Text("\(count)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(palette.inkMuted)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(palette.cardElevated, in: Capsule())
            Spacer()
        }
        .padding(.top, 4)
    }

    private func commentCard(_ item: ChapterCommentItem, highlightGod: Bool) -> some View {
        let isLiked = likedIDs.contains(item.id)
        let displayLikes = item.likes + (isLiked ? 1 : 0)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(item.author)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                if highlightGod || item.isGodComment {
                    StudyBadge(text: "神评", palette: palette)
                }
                Spacer()
                Text(item.createdAt)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            Text(item.content)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .lineSpacing(4.5)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button {
                    if isLiked {
                        likedIDs.remove(item.id)
                    } else {
                        likedIDs.insert(item.id)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .font(.caption)
                        Text("\(displayLikes)")
                            .font(.caption.monospacedDigit())
                    }
                    .foregroundStyle(isLiked ? palette.accent : palette.inkMuted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        (isLiked ? palette.accent.opacity(0.12) : palette.cardElevated),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16, elevated: highlightGod)
    }

    private func godHighlightRow(_ god: CommentAnchor) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                StudyBadge(text: "神评", palette: palette)
                Text("第 \(god.paragraphIndex + 1) 段")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
                Spacer()
            }
            Text(god.previewText)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .lineSpacing(4)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16, elevated: true)
    }

    private func localNoteCard(_ note: LocalNoteRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                StudyBadge(text: "我的批注", palette: palette)
                Text(note.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
                Spacer()
                Button(role: .destructive) {
                    onDeleteLocalNote(note.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除批注")
            }

            Text(note.content)
                .font(.subheadline)
                .foregroundStyle(palette.inkPrimary)
                .lineSpacing(4.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16)
    }

    private var emptyNotesCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "pencil.and.outline")
                .font(.title3)
                .foregroundStyle(palette.inkMuted)
            VStack(alignment: .leading, spacing: 2) {
                Text(anchor?.kind == .chapter ? "还没有本章书评" : "还没有个人批注")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                Text("在下方写下你的吐槽或批注，会保存在本地书房中。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer()
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var composerBar: some View {
        HStack(spacing: 10) {
            TextField(
                anchor?.kind == .chapter ? "写一条本章说 / 书评..." : "写一条本地段评批注...",
                text: $draftNote,
                axis: .vertical
            )
            .lineLimit(1...3)
            .font(.subheadline)
            .foregroundStyle(palette.inkPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(palette.cardBorder, lineWidth: palette.cardBorderWidth)
            )

            Button {
                submitDraft()
            } label: {
                Text("发布")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(palette.primaryButtonBg, in: Capsule())
            }
            .disabled(draftNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(draftNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1.0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(palette.canvasBottom.opacity(0.96))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.cardBorder)
                .frame(height: 0.6)
        }
    }

    private func submitDraft() {
        let trimmed = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAddLocalNote(trimmed)
        draftNote = ""
    }
}

// MARK: - Embedded Legado 3.0 Remote Comment WebView

private struct RemoteCommentWebView: UIViewRepresentable {
    let urlString: String
    let sourceKey: String?
    let reloadToken: UUID

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = LegadoNetwork.defaultUserAgent
        webView.allowsBackForwardNavigationGestures = true
        loadRequest(into: webView, coordinator: context.coordinator)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastURL != urlString
            || context.coordinator.lastSourceKey != sourceKey
            || context.coordinator.lastReloadToken != reloadToken {
            loadRequest(into: uiView, coordinator: context.coordinator)
        }
    }

    private func loadRequest(into webView: WKWebView, coordinator: Coordinator) {
        coordinator.lastURL = urlString
        coordinator.lastSourceKey = sourceKey
        coordinator.lastReloadToken = reloadToken
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return }

        let targetSourceKey = sourceKey
        let targetURL = url
        let rawURLString = urlString
        let requestID = UUID()
        coordinator.activeLoadID = requestID

        Task { @MainActor in
            let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
            if let key = targetSourceKey, !key.isEmpty {
                for cookie in LegadoRuntimeStore.shared.allCookies(sourceKey: key) where !cookie.isHTTPOnly {
                    await cookieStore.setCookie(cookie)
                }
            }
            guard coordinator.activeLoadID == requestID else { return }
            var request = URLRequest(url: targetURL)
            request.setValue(LegadoNetwork.defaultUserAgent, forHTTPHeaderField: "User-Agent")
            let cookieHeader = LegadoRuntimeStore.shared.getCookie(for: rawURLString, sourceKey: targetSourceKey)
            if !cookieHeader.isEmpty {
                request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            }
            webView.load(request)
        }
    }

    final class Coordinator {
        var lastURL: String = ""
        var lastSourceKey: String?
        var lastReloadToken: UUID = UUID()
        var activeLoadID = UUID()
    }
}
