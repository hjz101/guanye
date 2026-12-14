import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Manages ForwardWidget / Rex JS plugins:
/// - Local `.js` file import via document picker
/// - Remote URL subscription import (including deployed Cloudflare Worker `/widget.js` endpoints)
/// - Paste JS script import
/// - Enable/disable, inspect modules, and delete
struct CinemaPluginManagerView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    @State private var store = CinemaStore.shared
    @State private var showFileImporter = false
    @State private var showURLImportAlert = false
    @State private var showPasteSheet = false
    @State private var remoteURLInput = ""
    @State private var pastedScript = ""
    @State private var isImporting = false
    @State private var statusBanner: String?
    @State private var errorMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                importActionsRow

                if let statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(palette.accent)
                        Text(statusBanner)
                            .font(.caption)
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                    }
                    .padding(12)
                    .groupedStudyCard(palette)
                }

                if store.plugins.isEmpty {
                    emptyCard
                } else {
                    ForEach(store.plugins) { plugin in
                        pluginRowCard(plugin)
                    }
                }

                compatibilityNoteCard
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("JS 影视插件管理")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock(when: true)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [UTType.javaScript, UTType.sourceCode, UTType.plainText],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result)
        }
        .alert("从 URL 订阅 JS 插件", isPresented: $showURLImportAlert) {
            TextField("https://example.com/widget.js", text: $remoteURLInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("导入") {
                Task { await importFromURL() }
            }
        } message: {
            Text("支持标准 ForwardWidget / Rex JS 地址，以及已部署到 Cloudflare Workers 的 /widget.js 地址。")
        }
        .sheet(isPresented: $showPasteSheet) {
            pasteImportSheet
        }
        .alert("导入失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var importActionsRow: some View {
        HStack(spacing: 10) {
            importButton(title: "本地 .js", icon: "doc.badge.plus") {
                showFileImporter = true
            }
            importButton(title: "URL 订阅", icon: "link.badge.plus") {
                remoteURLInput = ""
                showURLImportAlert = true
            }
            importButton(title: "粘贴代码", icon: "doc.on.clipboard") {
                pastedScript = UIPasteboard.general.string ?? ""
                showPasteSheet = true
            }
        }
    }

    private func importButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.accent)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
            }
            .frame(maxWidth: .infinity, minHeight: 68)
            .groupedStudyCard(palette)
        }
        .buttonStyle(StudyCardPressStyle(pressedScale: 0.97))
        .disabled(isImporting)
    }

    private func pluginRowCard(_ plugin: CinemaPluginRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(plugin.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)
                        Text(plugin.kind.displayName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(palette.accent.opacity(0.13), in: Capsule())
                    }
                    Text("v\(plugin.version) · \(plugin.author)")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { plugin.enabled },
                    set: { _ in store.togglePlugin(id: plugin.id) }
                ))
                .labelsHidden()
                .tint(palette.accent)
            }

            if !plugin.description.isEmpty {
                Text(plugin.description)
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(2)
            }

            HStack(spacing: 8) {
                if !plugin.listModules.isEmpty {
                    capabilityBadge("榜单 \(plugin.listModules.count)")
                }
                if plugin.hasSearchVideos {
                    capabilityBadge("搜片")
                }
                if plugin.hasLoadDetail {
                    capabilityBadge("详情")
                }
                if plugin.hasLoadResource {
                    capabilityBadge("线路解析")
                }
                Spacer()
                Button(role: .destructive) {
                    withAnimation {
                        store.deletePlugin(id: plugin.id)
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private func capabilityBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(palette.inkSecondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(palette.cardElevated, in: Capsule())
    }

    private var emptyCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(palette.inkMuted)
            Text("尚未导入任何 JS 影视插件")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text("支持直接导入标准 ForwardWidget / Rex JS 文件（如 one-rex.js、大师兄(rex).js）。")
                .font(.caption)
                .foregroundStyle(palette.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 16)
        .groupedStudyCard(palette)
    }

    private var compatibilityNoteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("插件说明")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            Text("• 「片源 + 解析」插件会自动出现在「影视排行」与「全源搜片」中。")
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
            Text("• 「纯线路解析」插件（type: stream）会在打开豆瓣、TMDB 或搜索结果详情页时自动并发匹配播放线路。")
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
            Text("• Cloudflare Worker 服务端脚本（worker.js）请先部署到 Cloudflare Workers，再通过「URL 订阅」导入其 /widget.js 地址。")
                .font(.caption2)
                .foregroundStyle(palette.inkSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .groupedStudyCard(palette)
    }

    private var pasteImportSheet: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TextEditor(text: $pastedScript)
                    .font(.caption.monospaced())
                    .padding(10)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle("粘贴 JS 插件代码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showPasteSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        do {
                            let imported = try store.importPlugin(script: pastedScript)
                            showPasteSheet = false
                            statusBanner = "已导入「\(imported.name)」"
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                    .disabled(pastedScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: - Import Handlers

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let urls):
            var importedNames: [String] = []
            for url in urls {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                do {
                    let script = try String(contentsOf: url, encoding: .utf8)
                    let record = try store.importPlugin(script: script)
                    importedNames.append(record.name)
                } catch {
                    errorMessage = "\(url.lastPathComponent)：\(error.localizedDescription)"
                    return
                }
            }
            if !importedNames.isEmpty {
                statusBanner = "已导入：\(importedNames.joined(separator: "、"))"
            }
        }
    }

    private func importFromURL() async {
        let trimmed = remoteURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isImporting = true
        defer { isImporting = false }
        do {
            let record = try await store.importPlugin(fromRemoteURL: trimmed)
            statusBanner = "已订阅导入「\(record.name)」"
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
