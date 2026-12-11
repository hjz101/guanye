import SwiftData
import SwiftUI

/// Browses an OPDS 1.2 catalog: hierarchy, OpenSearch, and one-tap import into the shelf.
struct OPDSBrowserView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.modelContext) private var modelContext

    let catalog: OPDSCatalog
    var onImported: ((String) -> Void)? = nil

    @State private var stack: [URL] = []
    @State private var feed: OPDSFeed?
    @State private var loadedFeedURL: URL?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchText = ""
    @State private var importMessage: String?
    @State private var downloadingEntryIDs: Set<String> = []
    @State private var loadGeneration = UUID()

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var currentURL: URL { stack.last ?? catalog.url }
    private var feedURL: URL { loadedFeedURL ?? currentURL }

    var body: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 12) {
                pathBar
                if isLoading {
                    HStack(spacing: 8) {
                        ProgressView().tint(palette.accent)
                        Text("正在读取目录…").font(.caption).foregroundStyle(palette.inkSecondary)
                    }
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(palette.accent)
                        .padding(12)
                        .studyCard(palette, cornerRadius: 12, elevated: true)
                }
                if let feed {
                    if let template = feed.searchTemplate {
                        searchField(template: template)
                    }
                    entryList(feed)
                }
                if let importMessage {
                    Text(importMessage)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .navigationTitle(catalog.name)
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .task { await load(url: currentURL) }
    }

    private var pathBar: some View {
        HStack(spacing: 6) {
            Button {
                guard !stack.isEmpty else { return }
                stack.removeLast()
                Task { await load(url: currentURL) }
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(width: 30, height: 30)
                    .background(palette.cardElevated, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(stack.isEmpty)

            Text(stack.isEmpty ? "根目录" : "第 \(stack.count) 层")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
            Spacer()
        }
    }

    private func searchField(template: String) -> some View {
        HStack(spacing: 8) {
            TextField("搜索此书库", text: $searchText)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            Button {
                guard let url = OPDSCatalogRules.searchURL(template: template, terms: searchText, relativeTo: feedURL) else {
                    errorMessage = "此目录没有提供可用的搜索模板"
                    return
                }
                Task { await load(url: url, appendToStack: false) }
            } label: {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.accent)
                    .frame(width: 34, height: 34)
                    .background(palette.accent.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @ViewBuilder
    private func entryList(_ feed: OPDSFeed) -> some View {
        if feed.entries.isEmpty {
            Text("此目录暂无条目")
                .font(.subheadline)
                .foregroundStyle(palette.inkMuted)
                .padding(.vertical, 24)
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(feed.entries) { entry in
                        entryRow(entry)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: OPDSEntry) -> some View {
        let canNavigate = !entry.navigationLinks.isEmpty
        let downloadLink = OPDSCatalogRules.supportedAcquisitionLink(in: entry, relativeTo: feedURL)
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.title)
                .font(.bookSerif(size: 14, weight: .semibold))
                .foregroundStyle(palette.inkPrimary)
            if !entry.subtitle.isEmpty {
                Text(entry.subtitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(2)
            }
            HStack(spacing: 8) {
                if canNavigate, let link = entry.navigationLinks.first,
                   let url = link.absolute(relativeTo: feedURL) {
                    Button("进入分类") {
                        stack.append(url)
                        Task { await load(url: url) }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                }
                if let link = downloadLink,
                   let url = link.absolute(relativeTo: feedURL) {
                    Button(downloadingEntryIDs.contains(entry.id) ? "下载中…" : "下载入架") {
                        Task { await download(entry: entry, url: url, mediaType: link.mediaType) }
                    }
                    .disabled(downloadingEntryIDs.contains(entry.id))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.primaryButtonBg, in: Capsule())
                }
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 12)
    }

    private func load(url: URL, appendToStack: Bool = true) async {
        let generation = UUID()
        loadGeneration = generation
        isLoading = true
        errorMessage = nil
        defer {
            if loadGeneration == generation {
                isLoading = false
            }
        }
        do {
            let credentials = try OPDSCredentials.read(for: catalog)
            let result = try await OPDSClient.fetchFeed(url: url, username: credentials?.username, password: credentials?.password, credentialOrigin: catalog.url)
            guard !Task.isCancelled, loadGeneration == generation else { return }
            feed = result
            loadedFeedURL = result.sourceURL ?? url
        } catch is CancellationError {
            return
        } catch {
            guard loadGeneration == generation else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func download(entry: OPDSEntry, url: URL, mediaType: String?) async {
        guard downloadingEntryIDs.insert(entry.id).inserted else { return }
        defer { downloadingEntryIDs.remove(entry.id) }
        importMessage = "正在下载《\(entry.title)》…"
        do {
            let credentials = try OPDSCredentials.read(for: catalog)
            let result = try await OPDSClient.download(
                url: url, username: credentials?.username, password: credentials?.password, credentialOrigin: catalog.url,
                mediaType: mediaType, expectedExtensions: OPDSCatalogRules.supportedExtensions
            )
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString).appendingPathExtension(result.extension)
            try result.data.write(to: temp)
            defer { try? FileManager.default.removeItem(at: temp) }
            guard let imported = try? await AppFileImport.prepare(temp) else {
                importMessage = "不支持的文件格式"
                return
            }
            try AppFileImport.commitBook(imported, originalURL: temp, modelContext: modelContext)
            importMessage = "已加入书架：《\(imported.title)》"
            onImported?(imported.title)
        } catch {
            importMessage = "下载失败：\(error.localizedDescription)"
        }
    }
}

/// Manages saved OPDS catalogs and opens the browser.
struct OPDSCatalogListView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @StateObject private var store: OPDSCatalogStore
    @State private var showEditor = false

    init(store: OPDSCatalogStore = OPDSCatalogStore()) {
        _store = StateObject(wrappedValue: store)
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ZStack {
            StudyCanvasBackgroundView(palette: palette)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 12) {
                StudyPageHeader(subtitle: "Calibre-Web · Komga · Kavita", title: "私有书库 OPDS", palette: palette)

                if store.catalogs.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "server.rack")
                            .font(.largeTitle)
                            .foregroundStyle(palette.inkMuted)
                        Text("还没有添加书库。输入 NAS 上 OPDS 服务的 HTTPS 地址即可开始。")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(30)
                    .studyCard(palette)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(store.catalogs) { catalog in
                                NavigationLink {
                                    OPDSBrowserView(catalog: catalog)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "books.vertical")
                                            .foregroundStyle(palette.accent)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(catalog.name)
                                                .font(.bookSerif(size: 14, weight: .semibold))
                                                .foregroundStyle(palette.inkPrimary)
                                            Text(catalog.url.host ?? catalog.url.absoluteString)
                                                .font(.caption2)
                                                .foregroundStyle(palette.inkMuted)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                    .padding(13)
                                    .padding(.trailing, 44)
                                    .studyCard(palette, cornerRadius: 12)
                                }
                                .buttonStyle(.plain)
                                .overlay(alignment: .trailing) {
                                    Button(role: .destructive) { store.remove(id: catalog.id) } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(palette.inkSecondary)
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("删除书库")
                                }
                                .contextMenu {
                                    Button(role: .destructive) { store.remove(id: catalog.id) } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }

                Button("添加 OPDS 书库") { showEditor = true }
                    .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            .padding(16)
        }
        .navigationTitle("私有书库")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .sheet(isPresented: $showEditor) {
            OPDSCatalogEditor(store: store, existing: nil)
        }
    }
}

/// Add/edit an OPDS catalog. HTTPS-only when credentials are supplied.
struct OPDSCatalogEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @ObservedObject var store: OPDSCatalogStore

    let existing: OPDSCatalog?
    var onSave: (() -> Void)? = nil

    @State private var name = ""
    @State private var urlString = ""
    @State private var username = ""
    @State private var password = ""
    @State private var message: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    StudyPageHeader(subtitle: "Calibre-Web / Komga / Kavita", title: "添加私有书库", palette: palette)

                    field("书库名称", text: $name)
                    field("OPDS 地址（HTTPS）", text: $urlString)
                    field("用户名（可选）", text: $username)
                    SecureField("密码（可选）", text: $password)
                        .font(.caption)
                        .padding(10)
                        .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Text("使用账号密码时必须使用 HTTPS，避免明文传输凭据。密码保存在系统钥匙串。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)

                    if let message {
                        Text(message).font(.caption).foregroundStyle(palette.accent)
                    }

                    Button("保存") { save() }
                        .buttonStyle(StudyPrimaryPillButtonStyle(palette: palette))
                        .frame(maxWidth: .infinity)
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("OPDS 书库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { dismiss() }.foregroundStyle(palette.accent)
                }
            }
            .onAppear {
                guard let existing else { return }
                name = existing.name
                urlString = existing.url.absoluteString
                do {
                    if let credentials = try OPDSCredentials.read(for: existing) {
                        username = credentials.username
                        password = credentials.password
                    }
                } catch { message = error.localizedDescription }
            }
        }
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2).foregroundStyle(palette.inkMuted)
            TextField(title, text: text)
                .font(.caption)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(10)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func save() {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https" || url.scheme?.lowercased() == "http" else {
            message = "请填写有效的书库地址"
            return
        }
        let hasCredentials = !username.isEmpty || !password.isEmpty
        if hasCredentials, url.scheme?.lowercased() != "https" {
            message = "账号密码只能通过 HTTPS 发送"
            return
        }
        let catalog = OPDSCatalog(id: existing?.id ?? UUID(), name: name.isEmpty ? (url.host ?? "OPDS") : name, url: url, hasCredentials: hasCredentials)
        guard !store.catalogs.contains(where: { $0.id != catalog.id && $0.url == catalog.url }) else {
            message = "此书库地址已经添加"
            return
        }
        do {
            if hasCredentials { try OPDSCredentials(username: username, password: password).save(for: catalog) }
            else if case .failure(let error) = KeychainHelper.save("", account: catalog.keychainAccount) { throw error }
        } catch {
            message = error.localizedDescription
            return
        }
        store.add(catalog)
        onSave?()
        dismiss()
    }
}
