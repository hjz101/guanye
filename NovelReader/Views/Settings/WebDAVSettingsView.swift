import SwiftData
import SwiftUI

/// WebDAV cloud sync settings — redesigned per Scheme 4H:
/// Warm-terracotta glass hero card + 2×2 Bento control grid + floating Liquid Glass dual-action dock.
struct WebDAVSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    @Query(sort: \Book.lastReadAt, order: .reverse)
    private var allStoredBooks: [Book]
    @Query private var allSources: [BookSourceRecord]

    @State private var configStore = WebDAVConfigStore.shared
    @State private var isBusy = false
    @State private var activeAction: String?
    @State private var syncProgress: WebDAVSyncProgress?
    @State private var activeTask: Task<Void, Never>?
    @State private var statusMessage: String?
    @State private var hasConflictError = false
    @State private var lastTestPassed: Bool?
    @State private var showAccountSheet = false
    @State private var showBackupScopeSheet = false
    @State private var localBooksBytesSummary: String = ""
    @State private var replaceRuleCount: Int = 0
    @State private var noteCount: Int = 0
    @State private var sessionCount: Int = 0

    private var backupScopeSubtitle: String {
        let count = configStore.backupScope.enabledCount
        if count == WebDAVBackupScope.totalCount { return "全部 \(WebDAVBackupScope.totalCount) 项" }
        if count == 0 { return "未选择备份项" }
        return "已选 \(count)/\(WebDAVBackupScope.totalCount) 项"
    }

    private var shelfBooks: [Book] {
        allStoredBooks.filter(\.isInBookshelf)
    }

    private var localShelfBooks: [Book] {
        shelfBooks.filter { WebDAVSyncService.isLocalBookSourceType($0.sourceTypeRaw) }
    }

    private var customThemeAssetCount: Int {
        var names = Set<String>()
        for pack in themeManager.customPacks {
            names.formUnion(pack.referencedAssetFilenames)
        }
        return names.count
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var serverHostSummary: String {
        let raw = configStore.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: raw), let host = url.host, !host.isEmpty {
            return host
        }
        return raw.isEmpty ? "点击配置服务器" : raw
    }

    private var folderSummary: String {
        let trimmed = configStore.remoteFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "/NovelReader" : "/\(trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
    }

    private var testSubtitle: String {
        if activeAction == "test" && isBusy { return "正在检测…" }
        if let lastTestPassed {
            return lastTestPassed ? "连接通畅" : "连接异常"
        }
        return configStore.isCredentialsReady ? "点击验证连通" : "待填写凭据"
    }

    var body: some View {
        AnyView(
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    heroCloudCard
                    bentoActionGrid

                    if isBusy || statusMessage != nil || !configStore.lastAutoSyncStatus.isEmpty {
                        statusFeedbackCard
                    }
                }
                .adaptiveCenteredContent(maxWidth: 820)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 96)
            }
        )
        .tint(palette.accent)
        .studyCanvas(palette)
        .navigationTitle("WebDAV 备份同步")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .safeAreaInset(edge: .bottom) {
            floatingBottomActionDock
        }
        .sheet(isPresented: $showAccountSheet) {
            accountConfigSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showBackupScopeSheet) {
            backupScopeSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .task(id: localShelfBooks.count) {
            replaceRuleCount = (try? modelContext.fetchCount(FetchDescriptor<ReplaceRule>())) ?? 0
            noteCount = (try? modelContext.fetchCount(FetchDescriptor<LocalReaderNote>())) ?? 0
            sessionCount = (try? modelContext.fetchCount(FetchDescriptor<ReadingSession>())) ?? 0
            let bookIDs = localShelfBooks.map(\.id)
            let bytes = await Task.detached(priority: .utility) {
                bookIDs.reduce(Int64(0)) { sum, id in
                    sum + WebDAVSyncService.directorySizeBytes(at: WebDAVSyncService.localBookDirectory(for: id))
                }
            }.value
            localBooksBytesSummary = bytes > 0
                ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                : ""
        }
        .onSubmit { configStore.flushCredentials() }
        .onDisappear { configStore.flushCredentials() }
    }

    // MARK: - 4H Liquid Glass Cloud Hero Card

    private var heroCloudCard: some View {
        ZStack(alignment: .trailing) {
            // Subtle stylized cloud + books graphic on trailing edge
            ZStack {
                Image(systemName: "cloud.fill")
                    .font(.system(size: 74, weight: .regular))
                    .foregroundStyle(palette.accent.opacity(palette.isDarkAppearance ? 0.16 : 0.12))
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(palette.accent.opacity(0.75))
                    .offset(y: 6)
            }
            .padding(.trailing, 18)

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("WebDAV 云端书房")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(palette.inkPrimary)
                    Text("同步目录：\(folderSummary)")
                        .font(.caption.monospaced())
                        .foregroundStyle(palette.inkSecondary)
                }

                HStack(spacing: 8) {
                    Label("钥匙串加密保护", systemImage: "lock.shield.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(palette.accent.opacity(0.14), in: Capsule())

                    if let last = configStore.lastBackupDate {
                        Text("上次 \(last.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 126)
        .background(
            LinearGradient(
                colors: [
                    palette.accent.opacity(palette.isDarkAppearance ? 0.18 : 0.11),
                    palette.accent.opacity(0.02)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        )
        .studyCard(palette, cornerRadius: 22, showOrnament: false)
    }

    // MARK: - 2x2 Bento Grid

    private var bentoActionGrid: some View {
        let columnCount = horizontalSizeClass == .regular ? 3 : 2
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columnCount),
            spacing: 12
        ) {
            // 1. Account & Server Configuration
            Button {
                showAccountSheet = true
            } label: {
                bentoTile(
                    icon: "server.rack",
                    iconTint: palette.accent,
                    title: "账户服务器",
                    subtitle: serverHostSummary,
                    trailingBadge: configStore.isCredentialsReady ? "已配置" : "去配置"
                )
            }
            .buttonStyle(StudyCardPressStyle())

            // 2. Test Connection
            Button {
                startAction("test") { await runTest() }
            } label: {
                bentoTile(
                    icon: "antenna.radiowaves.left.and.right",
                    iconTint: lastTestPassed == true ? .green : (lastTestPassed == false ? .red : palette.accent),
                    title: "测试连接",
                    subtitle: testSubtitle,
                    isSpinning: isBusy && activeAction == "test"
                )
            }
            .buttonStyle(StudyCardPressStyle())
            .disabled(isBusy)

            // 3. Auto Silent Sync Toggle Tile
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(configStore.autoSyncEnabled ? palette.accent : palette.inkMuted)
                        .frame(width: 34, height: 34)
                        .background(
                            (configStore.autoSyncEnabled ? palette.accent : palette.inkMuted).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                    Spacer()
                    Toggle("", isOn: $configStore.autoSyncEnabled)
                        .labelsHidden()
                        .tint(palette.accent)
                }

                Spacer(minLength: 4)

                VStack(alignment: .leading, spacing: 2) {
                    Text("双端无感接力")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text(configStore.autoSyncEnabled ? "切后台上传 · 回前台自动合并" : "已关闭自动同步")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
            .studyCard(palette, cornerRadius: 18, showOrnament: false)

            // 4. Pending TXT Recovery
            NavigationLink(destination: PendingTXTRecoveryView()) {
                bentoTile(
                    icon: "bookmark.fill",
                    iconTint: palette.accent,
                    title: "TXT 定位恢复",
                    subtitle: "查看待恢复记录",
                    showChevron: true
                )
            }
            .buttonStyle(StudyCardPressStyle())

            // 5. Visual Sync Conflict & Diff Center
            NavigationLink(destination: SyncConflictCenterView()) {
                bentoTile(
                    icon: "arrow.triangle.branch",
                    iconTint: palette.accent,
                    title: "同步冲突中心",
                    subtitle: "差异合并 · 强制覆盖",
                    showChevron: true
                )
            }
            .buttonStyle(StudyCardPressStyle())

            // 6. Backup Scope Selector (Core + Themes + Local Books)
            Button {
                showBackupScopeSheet = true
            } label: {
                bentoTile(
                    icon: "checklist",
                    iconTint: palette.accent,
                    title: "备份内容",
                    subtitle: backupScopeSubtitle,
                    showChevron: true
                )
            }
            .buttonStyle(StudyCardPressStyle())
        }
    }

    private func bentoTile(
        icon: String,
        iconTint: Color,
        title: String,
        subtitle: String,
        trailingBadge: String? = nil,
        isSpinning: Bool = false,
        showChevron: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(iconTint)
                    .frame(width: 34, height: 34)
                    .background(iconTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Spacer()
                if isSpinning {
                    ProgressView().scaleEffect(0.8)
                } else if let trailingBadge {
                    Text(trailingBadge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.accent.opacity(0.11), in: Capsule())
                } else if showChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.inkMuted)
                }
            }

            Spacer(minLength: 4)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    // MARK: - Backup Scope Sheet (Per-Category Switches)

    private var backupScopeSheet: some View {
        let allSelected = configStore.backupScope.enabledCount == WebDAVBackupScope.totalCount
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    backupScopeCard
                    Text("「立即备份」「自动静默同步」与「云端恢复」均仅处理已开启的分类；API Key 与 WebDAV 密码仅存本机钥匙串，绝不上传。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("备份内容（\(configStore.backupScope.enabledCount)/\(WebDAVBackupScope.totalCount)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(allSelected ? "全不选" : "全选") {
                        configStore.setAllBackupScopes(!allSelected)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.accent)
                    .disabled(isBusy)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        showBackupScopeSheet = false
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.accent)
                }
            }
        }
    }

    private var backupScopeCard: some View {
        let detailTplCount = BookDetailTemplateStore.shared.userTemplates.count
        let reportTplCount = MonthlyReportTemplateStore.shared.userTemplates.count
        return VStack(alignment: .leading, spacing: 12) {
            scopeToggleRow(
                icon: "book.closed.fill",
                title: "书架与阅读进度",
                subtitle: "\(shelfBooks.count) 本书进度 · 书签、分组、养肥、书单、跨媒体、私密书架",
                isOn: $configStore.backupBooksAndProgress
            )
            Divider().opacity(0.22)
            scopeToggleRow(
                icon: "tray.2.fill",
                title: "书源与净化规则",
                subtitle: "\(allSources.count) 条书源 · \(replaceRuleCount) 条净化规则 · 订阅源、口味画像、高亮规则",
                isOn: $configStore.backupSourcesAndRules
            )
            Divider().opacity(0.22)
            scopeToggleRow(
                icon: "highlighter",
                title: "笔记、统计与深度阅读",
                subtitle: "\(noteCount) 条批注 · \(sessionCount) 条统计 · 精读笔记、热力图、生词本、人物志、伏笔、设定集",
                isOn: $configStore.backupNotesAndStudy
            )
            Divider().opacity(0.22)
            scopeToggleRow(
                icon: "textformat.size",
                title: "排版、手感与偏好设置",
                subtitle: "字号边距、翻页手感、单书配置、语境/智能排版、护眼墨水屏、动画、手账与场景规则",
                isOn: $configStore.backupReaderPreferences
            )
            Divider().opacity(0.22)
            scopeToggleRow(
                icon: "rectangle.3.group.fill",
                title: "自定义模板",
                subtitle: "\(detailTplCount) 套书籍详情页模板 · \(reportTplCount) 套阅读月报模板与偏好",
                isOn: $configStore.backupCustomTemplates
            )
            Divider().opacity(0.22)
            scopeToggleRow(
                icon: "paintpalette.fill",
                title: "自定义主题与素材",
                subtitle: "\(themeManager.customPacks.count) 套主题 · \(customThemeAssetCount) 项壁纸/图标（增量同步）",
                isOn: $configStore.backupThemes
            )
            Divider().opacity(0.22)
            scopeToggleRow(
                icon: "books.vertical.fill",
                title: "本地书籍原文件",
                subtitle: localShelfBooks.isEmpty
                    ? "当前无本地导入书籍"
                    : "\(localShelfBooks.count) 本本地书\(localBooksBytesSummary.isEmpty ? "" : "（约 \(localBooksBytesSummary)）") · 增量打包上传",
                isOn: $configStore.backupLocalBooks
            )
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 18, showOrnament: false)
    }

    private func scopeToggleRow(
        icon: String,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 28, height: 28)
                    .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(palette.accent)
        .disabled(isBusy)
    }

    // MARK: - Status Feedback & Live Progress Card

    private var statusFeedbackCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isBusy {
                let p = syncProgress
                let pct = Int(((p?.overallFraction ?? 0) * 100).rounded())
                HStack(spacing: 10) {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p?.phase.rawValue ?? "正在与 WebDAV 通信…")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        if let p {
                            let counter = p.stageTotal > 0 ? "（\(p.stageCompleted)/\(p.stageTotal)）" : ""
                            Text("\(p.currentItem)\(counter)")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 8)
                    if p != nil {
                        Text("\(pct)%")
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(palette.accent)
                    }
                    Button("取消") {
                        activeTask?.cancel()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .buttonStyle(.plain)
                    .frame(minWidth: 44, minHeight: 32)
                }

                if let p {
                    ProgressView(value: min(max(p.overallFraction, 0), 1))
                        .tint(palette.accent)

                    if !p.completedStages.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(p.completedStages, id: \.self) { line in
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(palette.accent)
                                    Text(line)
                                        .font(.caption2)
                                        .foregroundStyle(palette.inkSecondary)
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }
            if let statusMessage {
                Text(statusMessage)
                    .font(.footnote)
                    .foregroundStyle(palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if hasConflictError && !isBusy {
                HStack(spacing: 8) {
                    Button {
                        startAction("backup") { await runBackup(mergeOnConflict: true) }
                    } label: {
                        Text("先合并云端再备份")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(palette.cardElevated, in: Capsule())
                            .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)

                    Button {
                        configStore.compatSkipETagLock = true
                        startAction("backup") { await runBackup(forceOverwrite: true) }
                    } label: {
                        Text("兼容模式覆盖备份")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryButtonFg)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(palette.primaryButtonBg, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 2)
            }
            if !configStore.lastAutoSyncStatus.isEmpty {
                Text("自动同步：\(configStore.lastAutoSyncStatus)")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studyCard(palette, cornerRadius: 16, showOrnament: false)
    }

    // MARK: - Floating Liquid Glass Bottom Action Dock

    private var floatingBottomActionDock: some View {
        HStack(spacing: 10) {
            Button {
                startAction("backup") { await runBackup() }
            } label: {
                Label("立即备份", systemImage: "icloud.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryButtonFg)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.primaryButtonBg, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isBusy)

            Button {
                startAction("restore") { await runRestore() }
            } label: {
                Label("云端恢复", systemImage: "icloud.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(palette.cardElevated, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.8)
                    )
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
        }
        .padding(8)
        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
        .adaptiveHUDWidth(maxWidth: 540)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: - Account Configuration Sheet

    private var accountConfigSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Quick provider presets
                    VStack(alignment: .leading, spacing: 8) {
                        Text("常用服务商快捷填入")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkSecondary)

                        HStack(spacing: 8) {
                            providerPresetButton("坚果云", url: "https://dav.jianguoyun.com/dav/")
                            providerPresetButton("群晖 NAS", url: "https://nas.example.com:5006/")
                            providerPresetButton("Nextcloud", url: "https://cloud.example.com/remote.php/dav/files/")
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        fieldRow("服务器地址") {
                            TextField("https://dav.jianguoyun.com/dav/", text: $configStore.serverURL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        Divider().opacity(0.25)

                        fieldRow("账号 / 邮箱") {
                            TextField("账号或邮箱地址", text: $configStore.username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        Divider().opacity(0.25)

                        fieldRow("应用密码") {
                            SecureField("存于本机系统钥匙串", text: $configStore.password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        CredentialStatusView(state: configStore.credentialState, palette: palette, retry: configStore.retryCredential)

                        Divider().opacity(0.25)

                        fieldRow("远程备份目录") {
                            TextField("NovelReader", text: $configStore.remoteFolder)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        Divider().opacity(0.25)

                        Toggle(isOn: $configStore.compatSkipETagLock) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("兼容模式（跳过 ETag 条件锁）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.inkPrimary)
                                Text("Alist / OpenList / 网盘网关报 412 冲突时建议开启")
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        .tint(palette.accent)
                    }
                    .padding(14)
                    .studyCard(palette, cornerRadius: 18, showOrnament: false)

                    Text("兼容坚果云、群晖 NAS、Nextcloud 等标准 WebDAV 服务。密码仅加密保存在本机系统钥匙串中。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .studyCanvas(palette)
            .navigationTitle("WebDAV 账户配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        configStore.flushCredentials()
                        showAccountSheet = false
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(palette.accent)
                }
            }
        }
    }

    private func providerPresetButton(_ title: String, url: String) -> some View {
        Button {
            configStore.serverURL = url
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(palette.cardSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.cardBorder, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    private func fieldRow<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)
            field()
                .font(.subheadline)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - Sync Actions

    private func startAction(_ action: String, work: @escaping @MainActor () async -> Void) {
        activeTask?.cancel()
        activeTask = Task {
            await work()
            activeTask = nil
        }
    }

    private func runTest() async {
        configStore.flushCredentials()
        isBusy = true
        activeAction = "test"
        hasConflictError = false
        syncProgress = WebDAVSyncProgress(phase: .queuing, currentItem: "正在检测 WebDAV 连通性…", overallFraction: 0.4)
        statusMessage = nil
        defer {
            isBusy = false
            activeAction = nil
            syncProgress = nil
        }
        let service = WebDAVSyncService(config: configStore.snapshot)
        do {
            statusMessage = try await service.testConnection()
            lastTestPassed = true
        } catch is CancellationError {
            statusMessage = "已取消连接测试"
        } catch {
            lastTestPassed = false
            statusMessage = "测试失败：\(error.localizedDescription)"
        }
    }

    private func runBackup(mergeOnConflict: Bool = false, forceOverwrite: Bool = false) async {
        configStore.flushCredentials()
        isBusy = true
        activeAction = "backup"
        hasConflictError = false
        syncProgress = WebDAVSyncProgress(phase: .queuing, currentItem: "正在准备备份…", overallFraction: 0.02)
        statusMessage = nil
        defer {
            isBusy = false
            activeAction = nil
            syncProgress = nil
        }
        let service = WebDAVSyncService(config: configStore.snapshot)
        let scope = configStore.backupScope
        do {
            let payload: NovelReaderBackupPayload
            if mergeOnConflict {
                payload = try await service.syncCurrentSnapshotWithMerge(
                    from: modelContext,
                    scope: scope,
                    onDetailedProgress: { p in syncProgress = p }
                )
            } else {
                payload = try await service.uploadCurrentSnapshot(
                    from: modelContext,
                    scope: scope,
                    forceOverwrite: forceOverwrite,
                    onDetailedProgress: { p in syncProgress = p }
                )
            }
            configStore.lastBackupDate = .now
            let hadWarnings = syncProgress?.hasWarnings ?? false
            lastTestPassed = !hadWarnings
            let completed = syncProgress?.completedStages ?? []
            if hadWarnings {
                let headline = syncProgress?.currentItem ?? "备份未完整（存在跳过或失败的本地书籍）"
                let details = completed.isEmpty ? "" : "\n" + completed.map { "• \($0)" }.joined(separator: "\n")
                statusMessage = "\(headline)，请勿删除本地原文件：\(details)"
            } else if !completed.isEmpty {
                statusMessage = "备份成功：\n" + completed.map { "• \($0)" }.joined(separator: "\n")
            } else {
                statusMessage = "备份成功：已上传 \(payload.books.count) 本书进度、\(payload.notes.count) 条批注、\(payload.bookSources.count) 条书源、\(payload.themes?.customPacks.count ?? 0) 套主题。"
            }
        } catch is CancellationError {
            statusMessage = "已取消本次备份"
        } catch {
            let msg = error.localizedDescription
            hasConflictError = msg.contains("412") || msg.contains("云端") || msg.contains("变更")
            statusMessage = "备份失败：\(msg)"
        }
    }

    private func runRestore() async {
        configStore.flushCredentials()
        isBusy = true
        activeAction = "restore"
        hasConflictError = false
        syncProgress = WebDAVSyncProgress(phase: .downloadingSnapshot, currentItem: "正在拉取云端备份…", overallFraction: 0.05)
        statusMessage = nil
        defer {
            isBusy = false
            activeAction = nil
            syncProgress = nil
        }
        let service = WebDAVSyncService(config: configStore.snapshot)
        do {
            let summary = try await service.restoreBackup(
                into: modelContext,
                scope: configStore.backupScope,
                onDetailedProgress: { p in syncProgress = p }
            )
            lastTestPassed = true
            var msg = "恢复完成：更新 \(summary.booksUpdated) 本进度、新增 \(summary.booksAdded) 本书（含本地书原文件 \(summary.localBooksRestored) 本）、合并 \(summary.bookmarksAdded) 条书签、\(summary.notesAdded) 条批注、\(summary.sessionsAdded) 条阅读记录、\(summary.sourcesMerged) 条书源、\(summary.rulesMerged) 条净化规则、\(summary.themesMerged) 套自定义主题。"
            if !summary.localBooksRequiringImport.isEmpty {
                msg += " 以下本地书籍云端未存原文件，需手动导入：" + summary.localBooksRequiringImport.joined(separator: "、") + "。"
            }
            if summary.pendingTXTRecoveries > 0 {
                msg += " \(summary.pendingTXTRecoveries) 份 TXT 定位已保留在待恢复定位中。"
            }
            statusMessage = msg
        } catch is CancellationError {
            statusMessage = "已取消本次恢复"
        } catch {
            statusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }
}
