import SwiftData
import SwiftUI

struct DiscoverView: View {
    @Environment(CustomAPIConfigStore.self) private var apiConfig
    @Query(filter: #Predicate<BookSourceRecord> { $0.enabled })
    private var enabledBookSources: [BookSourceRecord]

    @State private var searchText = ""
    @State private var results: [SearchBookResult] = []
    @State private var isSearching = false
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if !results.isEmpty {
                    Section("搜索结果（\(results.count)）") {
                        ForEach(results) { item in
                            NavigationLink {
                                BookDetailView(result: item)
                            } label: {
                                searchResultRow(item)
                            }
                        }
                    }
                } else if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("快速开始") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(apiConfig.useMockMode ? "当前已启用自有 API Mock 模式" : "当前已连接自定义后端 API")
                                .font(.subheadline.weight(.medium))
                            Text("在顶部输入关键词搜索（如「长安」「星环」），或点击下方按钮浏览示例书库。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("浏览推荐 / 示例书库") {
                                Task { await performSearch(keyword: "") }
                            }
                            .buttonStyle(.borderedProminent)
                            .padding(.top, 4)
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .navigationTitle("发现")
            .searchable(text: $searchText, prompt: "搜索书名或作者")
            .onSubmit(of: .search) {
                Task { await performSearch(keyword: searchText) }
            }
            .overlay {
                if isSearching {
                    ProgressView("正在搜索...")
                        .padding(18)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private func searchResultRow(_ item: SearchBookResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text(item.sourceName)
                    .font(.caption2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.tint.opacity(0.14), in: Capsule())
            }

            Text(item.author)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if !item.intro.isEmpty {
                Text(item.intro)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if let latest = item.latestChapter, !latest.isEmpty {
                Text("最新：\(latest)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }

    private func performSearch(keyword: String) async {
        isSearching = true
        statusMessage = nil
        defer { isSearching = false }

        var aggregated: [SearchBookResult] = []
        var errors: [String] = []

        if apiConfig.isEnabled {
            let provider = CustomAPIProvider(config: apiConfig.snapshot)
            do {
                let apiResults = try await provider.search(keyword: keyword)
                aggregated.append(contentsOf: apiResults)
            } catch {
                errors.append("自有 API：\(error.localizedDescription)")
            }
        }

        // Concurrent search across enabled Legado 3.0 sources when keyword is non-empty
        let trimmedKey = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            let parsedSources = enabledBookSources.compactMap(\.parsedSource)
            await withTaskGroup(of: (String, Result<[SearchBookResult], Error>).self) { group in
                for source in parsedSources {
                    group.addTask {
                        do {
                            let items = try await LegadoProvider(source: source).search(keyword: trimmedKey)
                            return (source.bookSourceName, .success(items))
                        } catch {
                            return (source.bookSourceName, .failure(error))
                        }
                    }
                }
                for await (name, outcome) in group {
                    switch outcome {
                    case .success(let items):
                        aggregated.append(contentsOf: items)
                    case .failure(let err):
                        errors.append("\(name)：\(err.localizedDescription)")
                    }
                }
            }
        }

        results = aggregated
        if aggregated.isEmpty {
            statusMessage = errors.isEmpty ? "没有找到匹配的书籍" : errors.joined(separator: "\n")
        }
    }
}
