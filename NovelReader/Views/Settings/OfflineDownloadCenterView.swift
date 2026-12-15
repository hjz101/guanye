import SwiftUI
import SwiftData

/// Visual queue centre for chapter / manga / audio offline downloads.
struct OfflineDownloadCenterView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appPrivacyLocked) private var appPrivacyLocked
    @State private var manager = OfflineDownloadManager.shared
    @State private var statusMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activeCount: Int {
        manager.tasks.filter { $0.state.isTerminal == false }.count
    }

    private var failedCount: Int {
        manager.tasks.filter {
            if case .failed = $0.state { return true }
            return false
        }.count
    }

    var body: some View {
        StudyCanvasBackgroundView(palette: palette)
            .ignoresSafeArea()
            .overlay {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        StudyPageHeader(
                            subtitle: "章节 · 漫画 · 有声书，统一排队",
                            title: "缓存与下载",
                            palette: palette
                        )

                        controlCard
                        if let statusMessage {
                            Text(statusMessage)
                                .font(.footnote)
                                .foregroundStyle(palette.accent)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        if manager.tasks.isEmpty {
                            emptyCard
                                .transition(.opacity)
                        } else {
                            queueSection
                                .transition(.opacity)
                            spaceSection
                                .transition(.opacity)
                        }
                    }
                    .animation(AppMotion.snappy, value: manager.tasks.count)
                    .animation(AppMotion.snappy, value: manager.isPaused)
                    .animation(AppMotion.snappy, value: statusMessage)
                    .padding(16)
                }
            }
            .navigationTitle("下载中心")
            .navigationBarTitleDisplayMode(.inline)
            .hidesMainDock()
    }

    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: manager.isOnWiFi ? "wifi" : "antenna.radiowaves.left.and.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(manager.isOnWiFi ? palette.accent : palette.inkMuted)
                    .contentTransition(.symbolEffect(.replace))
                Text(manager.networkDescription)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Text("\(activeCount) 项待处理")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.inkMuted)
            }

            Toggle(isOn: Binding(
                get: { manager.wifiOnly },
                set: { manager.setWiFiOnly($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("仅 Wi-Fi 缓存").font(.footnote.weight(.medium)).foregroundStyle(palette.inkPrimary)
                    Text("蜂窝网络下自动暂停排队任务").font(.caption2).foregroundStyle(palette.inkMuted)
                }
            }
            .tint(palette.accent)

            HStack(spacing: 8) {
                Button { manager.isPaused ? manager.resume() : manager.pause() } label: {
                    Label(manager.isPaused ? "继续" : "暂停", systemImage: manager.isPaused ? "play.fill" : "pause.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                .disabled(activeCount == 0 && !manager.isPaused)

                if failedCount > 0 {
                    Button {
                        let count = manager.retryAllFailed()
                        if count > 0 {
                            statusMessage = "已重新加入 \(count) 项失败任务"
                        }
                    } label: {
                        Label("重试失败 (\(failedCount))", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .liquidGlassSurface(palette, in: Capsule(), interactive: true, tintOverride: palette.accent.opacity(0.12))
                    }
                    .buttonStyle(.plain)
                    .disabled(appPrivacyLocked)
                }

                Spacer(minLength: 4)

                Button("清除已完成") { manager.clearCompleted() }
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .buttonStyle(.plain)
                    .disabled(!manager.tasks.contains { $0.state.isTerminal })
            }
        }
        .padding(14)
        .studyCard(palette)
    }

    private var emptyCard: some View {
        VStack(spacing: 9) {
            Image(systemName: "arrow.down.to.line")
                .font(.largeTitle)
                .foregroundStyle(palette.inkMuted)
            Text("暂无下载任务\n在阅读页或听书页发起缓存后会显示在这里")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(30)
        .studyCard(palette)
    }

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("下载队列").font(.bookSerif(size: 16, weight: .semibold)).foregroundStyle(palette.inkSecondary)
            LazyVStack(spacing: 10) {
                ForEach(manager.tasks) { task in
                    taskRow(task)
                }
            }
        }
    }

    @ViewBuilder
    private func taskRow(_ task: OfflineDownloadTask) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: icon(for: task.kind))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.accent)
                Text(task.title)
                    .font(.subheadline)
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)
                Spacer()
                Button {
                    manager.cancel(id: task.id)
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(palette.inkMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("取消下载")
            }

            HStack(spacing: 8) {
                Text(task.bookTitle)
                    .font(.bookSerif(size: 11))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
                Spacer()
                statusLabel(task.state)
            }
            if case .failed = task.state {
                Button("重试此项") { manager.retry(id: task.id) }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                    .disabled(appPrivacyLocked)
            }

            if case .running(let progress) = task.state {
                ProgressView(value: progress)
                    .tint(palette.accent)
            }
        }
        .padding(12)
        .studyCard(palette, cornerRadius: 12)
    }

    @ViewBuilder
    private func statusLabel(_ state: OfflineDownloadState) -> some View {
        switch state {
        case .queued:
            Text("排队中").font(.caption2).foregroundStyle(palette.inkMuted)
        case .running(let progress):
            Text("\(Int(progress * 100))%").font(.system(size: 11, design: .monospaced)).foregroundStyle(palette.accent)
        case .paused:
            Text("已暂停").font(.caption2).foregroundStyle(palette.inkMuted)
        case .succeeded:
            Label("完成", systemImage: "checkmark.circle.fill").font(.caption2).foregroundStyle(palette.accent)
        case .failed(let message):
            Text("失败：\(message)").font(.caption2).foregroundStyle(palette.destructiveInk).lineLimit(1)
        }
    }

    private func icon(for kind: OfflineDownloadKind) -> String {
        switch kind {
        case .chapter: return "doc.text"
        case .mangaPage: return "photo"
        case .audioEpisode: return "headphones"
        }
    }

    private var spaceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("按书籍占用").font(.bookSerif(size: 16, weight: .semibold)).foregroundStyle(palette.inkSecondary)
            ForEach(manager.groupedSpace, id: \.bookID) { group in
                HStack {
                    Text(group.title).font(.bookSerif(size: 14)).foregroundStyle(palette.inkPrimary).lineLimit(2)
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: group.bytes, countStyle: .file))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(palette.inkMuted)
                    Button("清理") { clearBook(group.bookID) }
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .disabled(manager.activePlaybackBookID == group.bookID || appPrivacyLocked)
                }
                if manager.activePlaybackBookID == group.bookID {
                    Text("正在播放，暂不清理该书缓存")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }
        }
        .padding(14)
        .studyCard(palette)
    }

    private func clearBook(_ id: UUID) {
        guard !appPrivacyLocked, manager.activePlaybackBookID != id else { return }
        do {
            let query = FetchDescriptor<Book>(predicate: #Predicate { $0.id == id })
            guard let book = try modelContext.fetch(query).first else { return }
            try BookCacheStorage.clear(book: book, context: modelContext, manager: manager)
            statusMessage = "已清理《\(book.title)》缓存"
        } catch { statusMessage = "读取书籍失败：\(error.localizedDescription)" }
    }
}
