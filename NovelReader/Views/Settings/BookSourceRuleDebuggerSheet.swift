import SwiftUI
import UIKit

struct BookSourceRuleDebuggerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let record: BookSourceRecord

    private enum StageState: Equatable {
        case idle
        case running
        case success(ms: Int, summary: String, detail: String)
        case failure(ms: Int, reason: String)
    }

    @State private var keyword = "诡秘"
    @State private var isRunningPipeline = false
    @State private var debugTask: Task<Void, Never>? = nil

    @State private var searchState: StageState = .idle
    @State private var detailState: StageState = .idle
    @State private var tocState: StageState = .idle
    @State private var contentState: StageState = .idle

    @State private var searchResults: [SearchBookResult] = []
    @State private var selectedBookIndex = 0
    @State private var fetchedChapters: [ChapterMeta] = []
    @State private var selectedChapterIndex = 0
    @State private var copiedToast = false
    @State private var showRuleHelp = false
    @State private var showCookieInspector = false

    private let quickKeywords = ["诡秘", "斗破", "凡人", "剑来", "庆余年"]

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var parsedSource: LegadoBookSource? {
        record.parsedSource
    }

    var body: some View {
        NavigationStack {
            List {
                headerControlSection

                if let source = parsedSource {
                    stageCard(
                        number: 1,
                        title: "搜索规则（ruleSearch）",
                        ruleSnippet: source.searchUrl ?? "未配置 searchUrl",
                        state: searchState,
                        canRerun: !isRunningPipeline,
                        onRerun: { startStepSearch(source: source) }
                    ) {
                        if searchResults.count > 1 {
                            Picker("测试书籍", selection: $selectedBookIndex) {
                                ForEach(Array(searchResults.prefix(8).enumerated()), id: \.offset) { idx, item in
                                    Text("\(item.title) · \(item.author)").tag(idx)
                                }
                            }
                            .pickerStyle(.menu)
                            .font(.caption)
                        }
                    }

                    stageCard(
                        number: 2,
                        title: "详情与目录规则（ruleBookInfo / ruleToc）",
                        ruleSnippet: source.ruleToc?.chapterList ?? "未配置 chapterList",
                        state: detailState,
                        canRerun: !isRunningPipeline && searchResults.indices.contains(selectedBookIndex),
                        onRerun: { startStepDetailAndTOC(source: source) }
                    ) {
                        EmptyView()
                    }

                    stageCard(
                        number: 3,
                        title: "目录列表抽样（章节挑选）",
                        ruleSnippet: source.ruleToc?.chapterName ?? "默认章节名规则",
                        state: tocState,
                        canRerun: !isRunningPipeline && !fetchedChapters.isEmpty,
                        onRerun: { startStepContent(source: source) }
                    ) {
                        if !fetchedChapters.isEmpty {
                            let sampleIndices = sampleChapterIndices(count: fetchedChapters.count)
                            Picker("测试章节", selection: $selectedChapterIndex) {
                                ForEach(sampleIndices, id: \.self) { idx in
                                    Text("第 \(idx + 1) 章 · \(fetchedChapters[idx].title)").tag(idx)
                                }
                            }
                            .pickerStyle(.menu)
                            .font(.caption)
                        }
                    }

                    stageCard(
                        number: 4,
                        title: source.isAudioSource ? "音频流规则（ruleContent）" : "正文提取规则（ruleContent）",
                        ruleSnippet: source.ruleContent?.content ?? "未配置 content 规则",
                        state: contentState,
                        canRerun: !isRunningPipeline && fetchedChapters.indices.contains(selectedChapterIndex),
                        onRerun: { startStepContent(source: source) }
                    ) {
                        EmptyView()
                    }
                } else {
                    ContentUnavailableView(
                        "书源 JSON 解析失败",
                        systemImage: "exclamationmark.triangle",
                        description: Text("请检查该书源的 JSON 格式是否完整。")
                    )
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .studyCanvas(palette)
            .navigationTitle("书源规则分步调试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") {
                        debugTask?.cancel()
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showRuleHelp = true
                    } label: {
                        Image(systemName: "book.pages")
                    }
                    .accessibilityLabel("书源规则速查")

                    Button {
                        showCookieInspector = true
                    } label: {
                        Image(systemName: "key.horizontal")
                    }
                    .accessibilityLabel("Cookie 检查与备份")

                    Button {
                        UIPasteboard.general.string = buildDiagnosticReport()
                        copiedToast = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                            copiedToast = false
                        }
                    } label: {
                        Image(systemName: copiedToast ? "checkmark" : "doc.on.doc")
                    }
                    .disabled(searchState == .idle)
                    .accessibilityLabel("复制调试报告")
                }
            }
            .sheet(isPresented: $showRuleHelp) {
                BookSourceRuleHelpSheet()
            }
            .sheet(isPresented: $showCookieInspector) {
                BookSourceCookieInspectorSheet(sourceName: record.name, sourceURL: record.sourceURL)
            }
            .onDisappear {
                debugTask?.cancel()
            }
        }
    }

    private var headerControlSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.name)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(palette.inkPrimary)
                        Text(record.sourceURL)
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    }
                    Spacer()
                    if isRunningPipeline {
                        Button("停止") {
                            debugTask?.cancel()
                            isRunningPipeline = false
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    } else if let source = parsedSource {
                        Button {
                            runFullPipeline(source: source)
                        } label: {
                            Label("全流程调试", systemImage: "play.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primaryButtonFg)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(palette.primaryButtonBg, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(palette.inkMuted)
                    TextField("输入测试书名…", text: $keyword)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.subheadline)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(quickKeywords, id: \.self) { kw in
                            Button(kw) {
                                keyword = kw
                            }
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(keyword == kw ? palette.primaryButtonFg : palette.inkSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(keyword == kw ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
            .studyListRow(palette)
        }
    }

    private func stageCard<Extra: View>(
        number: Int,
        title: String,
        ruleSnippet: String,
        state: StageState,
        canRerun: Bool,
        onRerun: @escaping () -> Void,
        @ViewBuilder extra: () -> Extra
    ) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("\(number)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(width: 20, height: 20)
                        .background(stageTint(state), in: Circle())

                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)

                    Spacer()

                    if canRerun {
                        Button("单步测") {
                            onRerun()
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .buttonStyle(.plain)
                    }
                }

                Text(ruleSnippet)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(2)

                extra()

                switch state {
                case .idle:
                    Text("等待执行")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                case .running:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).tint(palette.accent)
                        Text("正在请求并解析规则…")
                            .font(.caption2)
                            .foregroundStyle(palette.inkSecondary)
                    }
                case .success(let ms, let summary, let detail):
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(summary)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                        Text("\(ms) ms")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(palette.inkSecondary)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .textSelection(.enabled)
                    }
                case .failure(let ms, let reason):
                    HStack(spacing: 6) {
                        Image(systemName: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                        Text("规则失败（\(ms) ms）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                    Text(reason)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.red.opacity(0.9))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .textSelection(.enabled)
                }
            }
            .padding(.vertical, 4)
            .studyListRow(palette)
        }
    }

    private func stageTint(_ state: StageState) -> Color {
        switch state {
        case .idle: return palette.inkMuted
        case .running: return palette.accent
        case .success: return .green
        case .failure: return .red
        }
    }

    private func sampleChapterIndices(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        var indices = Array(0..<min(5, count))
        if count > 5 {
            indices.append(count - 1)
        }
        return indices
    }

    private func runFullPipeline(source: LegadoBookSource) {
        debugTask?.cancel()
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        isRunningPipeline = true
        searchResults = []
        fetchedChapters = []
        selectedBookIndex = 0
        selectedChapterIndex = 0
        searchState = .running
        detailState = .idle
        tocState = .idle
        contentState = .idle

        debugTask = Task {
            defer { isRunningPipeline = false }
            let provider = LegadoProvider(source: source)
            let okSearch = await executeSearch(provider: provider, keyword: kw)
            guard okSearch, !Task.isCancelled else { return }
            let okToc = await executeDetailAndTOC(provider: provider, source: source)
            guard okToc, !Task.isCancelled else { return }
            await executeContent(provider: provider, source: source)
        }
    }

    private func startStepSearch(source: LegadoBookSource) {
        debugTask?.cancel()
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        isRunningPipeline = true
        searchState = .running
        debugTask = Task {
            defer { isRunningPipeline = false }
            let provider = LegadoProvider(source: source)
            _ = await executeSearch(provider: provider, keyword: kw)
        }
    }

    private func startStepDetailAndTOC(source: LegadoBookSource) {
        debugTask?.cancel()
        isRunningPipeline = true
        debugTask = Task {
            defer { isRunningPipeline = false }
            let provider = LegadoProvider(source: source)
            _ = await executeDetailAndTOC(provider: provider, source: source)
        }
    }

    private func startStepContent(source: LegadoBookSource) {
        debugTask?.cancel()
        isRunningPipeline = true
        debugTask = Task {
            defer { isRunningPipeline = false }
            let provider = LegadoProvider(source: source)
            await executeContent(provider: provider, source: source)
        }
    }

    private func executeSearch(provider: LegadoProvider, keyword: String) async -> Bool {
        searchState = .running
        let t0 = Date()
        do {
            let results = try await provider.search(keyword: keyword)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            searchResults = results
            selectedBookIndex = 0
            if results.isEmpty {
                searchState = .failure(ms: ms, reason: "搜索返回 0 条结果，请检查 searchUrl 或 ruleSearch.bookList")
                return false
            }
            let preview = results.prefix(3).enumerated().map { idx, b in
                "[\(idx + 1)] \(b.title) · \(b.author)\nURL: \(b.bookURL.prefix(90))"
            }.joined(separator: "\n")
            searchState = .success(ms: ms, summary: "命中 \(results.count) 本", detail: preview)
            return true
        } catch {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            searchState = .failure(ms: ms, reason: error.localizedDescription)
            return false
        }
    }

    private func executeDetailAndTOC(provider: LegadoProvider, source: LegadoBookSource) async -> Bool {
        guard searchResults.indices.contains(selectedBookIndex) else { return false }
        let chosen = searchResults[selectedBookIndex]
        detailState = .running
        tocState = .running
        let t0 = Date()
        let descriptor = BookDescriptor(
            id: UUID(),
            title: chosen.title,
            sourceType: source.preferredBookSourceType,
            sourceIdentifier: source.bookSourceUrl,
            bookURL: chosen.bookURL,
            tocURL: chosen.tocURL
        )
        do {
            let (chapters, info) = try await provider.fetchChaptersAndBookInfo(for: descriptor, extractBookInfo: true)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            let infoLines = [
                info?.author.map { "作者：\($0)" },
                info?.kind.map { "分类：\($0)" },
                info?.lastChapter.map { "最新：\($0)" },
                info?.intro.map { "简介：\($0.prefix(80))" }
            ].compactMap { $0 }.joined(separator: "\n")
            detailState = .success(
                ms: ms,
                summary: info == nil ? "直连目录页（无额外详情字段）" : "详情字段解析成功",
                detail: infoLines.isEmpty ? "bookURL: \(chosen.bookURL)" : infoLines
            )

            fetchedChapters = chapters
            selectedChapterIndex = 0
            if chapters.isEmpty {
                tocState = .failure(ms: ms, reason: "目录返回 0 章，请检查 ruleToc.chapterList")
                return false
            }
            let tocPreview = chapters.prefix(4).map { "\($0.index + 1). \($0.title)" }.joined(separator: "\n")
            tocState = .success(ms: ms, summary: "共 \(chapters.count) 章", detail: tocPreview)
            return true
        } catch {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            detailState = .failure(ms: ms, reason: error.localizedDescription)
            tocState = .failure(ms: ms, reason: "依赖详情/目录阶段，未继续")
            return false
        }
    }

    private func executeContent(provider: LegadoProvider, source: LegadoBookSource) async {
        guard searchResults.indices.contains(selectedBookIndex),
              fetchedChapters.indices.contains(selectedChapterIndex) else { return }
        let chosen = searchResults[selectedBookIndex]
        let chapter = fetchedChapters[selectedChapterIndex]
        contentState = .running
        let t0 = Date()
        let descriptor = BookDescriptor(
            id: UUID(),
            title: chosen.title,
            sourceType: source.preferredBookSourceType,
            sourceIdentifier: source.bookSourceUrl,
            bookURL: chosen.bookURL,
            tocURL: chosen.tocURL
        )
        do {
            if source.isAudioSource {
                let stream = try await provider.fetchAudioStream(for: descriptor, chapter: chapter)
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                contentState = .success(
                    ms: ms,
                    summary: "解析到音频流",
                    detail: stream.url.absoluteString
                )
            } else {
                let body = try await provider.fetchContent(for: descriptor, chapter: chapter)
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                contentState = .success(
                    ms: ms,
                    summary: "提取 \(body.count) 字（\(chapter.title)）",
                    detail: String(body.prefix(260))
                )
            }
        } catch {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            contentState = .failure(ms: ms, reason: error.localizedDescription)
        }
    }

    private func buildDiagnosticReport() -> String {
        func format(_ name: String, _ state: StageState) -> String {
            switch state {
            case .idle: return "[\(name)] 未执行"
            case .running: return "[\(name)] 执行中"
            case .success(let ms, let summary, let detail):
                return "[\(name)] ✅ \(summary) (\(ms)ms)\n\(detail)"
            case .failure(let ms, let reason):
                return "[\(name)] ❌ 失败 (\(ms)ms)\n\(reason)"
            }
        }
        return [
            "观页书源规则调试报告",
            "书源：\(record.name) (\(record.sourceURL))",
            "测试词：\(keyword)",
            format("1.搜索", searchState),
            format("2.详情", detailState),
            format("3.目录", tocState),
            format("4.正文", contentState)
        ].joined(separator: "\n\n")
    }
}
