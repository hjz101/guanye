import PhotosUI
import SwiftUI

/// Standalone Email OTP account sheet for Theme Hub (isolated `@State` for SwiftUI < 8 KB stack safety).
struct ThemeHubAuthSheet: View {
    let catalogURL: String
    let palette: AppSkinPalette
    let onAuthenticated: (ThemeStoreHubUser) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var store = ThemeStoreClient.shared
    @State private var email = ""
    @State private var code = ""
    @State private var displayName = ""
    @State private var inviteCode = ""
    @State private var step = 0 // 0 = email, 1 = verify
    @State private var busy = false
    @State private var hint: String?

    var body: some View {
        NavigationStack {
            Form {
                if let user = store.hubUser {
                    Section("当前已登录广场账号") {
                        LabeledContent("昵称", value: user.displayName)
                        if let mail = user.email {
                            LabeledContent("邮箱", value: mail)
                        }
                        LabeledContent("角色", value: user.role == "admin" ? "管理员" : "创作者")
                    }
                    .listRowBackground(palette.cardSurface)

                    Section {
                        Button("退出登录", role: .destructive) {
                            Task {
                                await store.logoutHub(catalogURL: catalogURL)
                                dismiss()
                            }
                        }
                        .foregroundStyle(palette.destructiveInk)
                    }
                    .listRowBackground(palette.cardSurface)
                } else {
                    Section("邮箱验证码登录 / 注册") {
                        TextField("name@example.com", text: $email)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .disabled(step == 1)

                        if step == 0 {
                            TextField("邀请码（新账号邀请制填写，已有账号留空）", text: $inviteCode)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }

                        if step == 1 {
                            TextField("6 位数字验证码", text: $code)
                                .keyboardType(.numberPad)
                            TextField("创作者昵称（首次注册生效，可选）", text: $displayName)
                        }
                    }
                    .listRowBackground(palette.cardSurface)

                    if let hint {
                        Section {
                            Text(hint)
                                .font(.caption)
                                .foregroundStyle(palette.accent)
                        }
                        .listRowBackground(palette.cardSurface)
                    }

                    Section {
                        if step == 0 {
                            Button {
                                Task { await sendOTP() }
                            } label: {
                                HStack {
                                    if busy { ProgressView().controlSize(.small) }
                                    Text(busy ? "发送中…" : "发送邮箱验证码")
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .disabled(busy || !email.contains("@"))
                        } else {
                            Button {
                                Task { await verifyOTP() }
                            } label: {
                                HStack {
                                    if busy { ProgressView().controlSize(.small) }
                                    Text(busy ? "验证中…" : "验证并登录")
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .disabled(busy || code.trimmingCharacters(in: .whitespaces).count != 6)

                            Button("更换邮箱") {
                                step = 0
                                code = ""
                                hint = nil
                            }
                        }
                    }
                    .listRowBackground(palette.cardSurface)
                }
            }
            .scrollContentBackground(.hidden)
            .groupedStudyCanvas(palette)
            .foregroundStyle(palette.inkPrimary)
            .tint(palette.accent)
            .navigationTitle("广场创作者账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func sendOTP() async {
        busy = true
        hint = nil
        defer { busy = false }
        do {
            hint = try await store.sendHubOTP(email: email, inviteCode: inviteCode, catalogURL: catalogURL)
            step = 1
        } catch {
            hint = error.localizedDescription
        }
    }

    private func verifyOTP() async {
        busy = true
        hint = nil
        defer { busy = false }
        do {
            let user = try await store.verifyHubOTP(email: email, code: code, displayName: displayName, inviteCode: inviteCode, catalogURL: catalogURL)
            onAuthenticated(user)
            dismiss()
        } catch {
            hint = error.localizedDescription
        }
    }
}

/// Direct In-App Theme Pack Publisher / Revision Pusher (isolated `@State` for stack safety).
struct ThemeHubPublishSheet: View {
    let catalogURL: String
    let palette: AppSkinPalette
    var initialPackID: String? = nil
    let onPublished: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(ThemeManager.self) private var themeManager
    @State private var store = ThemeStoreClient.shared
    @State private var selectedPackID: String = ""
    @State private var tagsText: String = "清朗极简"
    @State private var changelog: String = ""
    @State private var includePosterPreview: Bool = true
    @State private var pickedPhotoItems: [PhotosPickerItem] = []
    @State private var extraPreviewJPEGs: [Data] = []
    @State private var isUploading: Bool = false
    @State private var errorMessage: String?
    @State private var showAuthSheet: Bool = false

    private var customPacks: [ThemePack] { themeManager.customPacks }
    private var selectedPack: ThemePack? {
        customPacks.first(where: { $0.id == selectedPackID }) ?? customPacks.first
    }

    private var matchingRemoteID: String? {
        guard let pack = selectedPack,
              let remote = pack.remoteSource,
              let normalizedTarget = ThemeStoreClient.normalizedCatalogURL(from: catalogURL),
              let normalizedPack = ThemeStoreClient.normalizedCatalogURL(from: remote.catalogBaseURL),
              normalizedTarget.caseInsensitiveCompare(normalizedPack) == .orderedSame,
              let me = store.hubUser else {
            return nil
        }
        // Only push revision if the remote work belongs to current author or user is admin
        if let catalogItem = store.activeItems.first(where: { $0.id == remote.remoteID }),
           catalogItem.authorId == me.id || me.role == "admin" {
            return remote.remoteID
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if store.hubUser == nil {
                    Section("先登录创作者账号") {
                        Text("登录观页主题广场账号后，可将本地主题一键导出并发布或推送新版本。")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                        Button("立即登录 / 注册") { showAuthSheet = true }
                    }
                    .listRowBackground(palette.cardSurface)
                } else if customPacks.isEmpty {
                    Section {
                        Text("你还没有自定义本地主题。先在「主题工坊」复制或新建一套主题后再来投稿。")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .listRowBackground(palette.cardSurface)
                } else {
                    Section("选择要发布的本地主题") {
                        Picker("本地主题", selection: $selectedPackID) {
                            ForEach(customPacks) { pack in
                                Text(pack.name).tag(pack.id)
                            }
                        }
                        if let remoteID = matchingRemoteID, let pack = selectedPack {
                            Label(
                                "已关联广场作品（\(remoteID)），将推送 v\((pack.remoteSource?.installedRevision ?? 1) + 1)",
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                        } else {
                            Label("将作为新主题上架到广场", systemImage: "sparkles")
                                .font(.caption)
                                .foregroundStyle(palette.inkSecondary)
                        }
                    }
                    .listRowBackground(palette.cardSurface)

                    Section("上架信息") {
                        TextField("标签（逗号分隔，最多 6 个）", text: $tagsText)
                        TextField(
                            matchingRemoteID != nil ? "本次更新日志（App 内可见）" : "版本说明（默认：首次发布）",
                            text: $changelog,
                            axis: .vertical
                        )
                        .lineLimit(2...4)
                        Toggle("自动生成双模色卡预览图上传", isOn: $includePosterPreview)

                        let screenshotLabel = extraPreviewJPEGs.isEmpty ? "附带真机实景截图（最多 3 张）" : "已选 \(extraPreviewJPEGs.count) 张实景截图（点击重选）"
                        let pickerAccent = palette.accent
                        PhotosPicker(
                            selection: $pickedPhotoItems,
                            maxSelectionCount: 3,
                            matching: .images
                        ) {
                            Label(screenshotLabel, systemImage: "photo.on.rectangle.angled")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(pickerAccent)
                        }

                        if !extraPreviewJPEGs.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Array(extraPreviewJPEGs.enumerated()), id: \.offset) { idx, data in
                                        if let uiImg = UIImage(data: data) {
                                            ZStack(alignment: .topTrailing) {
                                                Image(uiImage: uiImg)
                                                    .resizable()
                                                    .scaledToFill()
                                                    .frame(width: 68, height: 112)
                                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                Button {
                                                    extraPreviewJPEGs.remove(at: idx)
                                                } label: {
                                                    Image(systemName: "xmark.circle.fill")
                                                        .font(.caption)
                                                        .foregroundStyle(palette.primaryButtonFg, palette.inkPrimary.opacity(0.72))
                                                        .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                                                        .padding(4)
                                                        .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                    .listRowBackground(palette.cardSurface)

                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(palette.destructiveInk)
                        }
                        .listRowBackground(palette.cardSurface)
                    }

                    Section {
                        Button {
                            Task { await performPublish() }
                        } label: {
                            HStack {
                                if isUploading { ProgressView().controlSize(.small) }
                                Text(isUploading ? "正在打包并上传…" : (matchingRemoteID != nil ? "推送新版本" : "立即发布到广场"))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .disabled(isUploading || selectedPack == nil)
                    }
                    .listRowBackground(palette.cardSurface)
                }
            }
            .scrollContentBackground(.hidden)
            .groupedStudyCanvas(palette)
            .foregroundStyle(palette.inkPrimary)
            .tint(palette.accent)
            .navigationTitle("发布到主题广场")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if let user = store.hubUser {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(user.displayName) { showAuthSheet = true }
                            .font(.caption.weight(.semibold))
                    }
                }
            }
            .onAppear {
                if selectedPackID.isEmpty {
                    if let initialPackID, customPacks.contains(where: { $0.id == initialPackID }) {
                        selectedPackID = initialPackID
                    } else if let first = customPacks.first {
                        selectedPackID = first.id
                    }
                }
            }
            .task {
                await store.fetchHubCurrentUser(catalogURL: catalogURL)
            }
            .onChange(of: pickedPhotoItems) { _, items in
                Task { await loadPickedScreenshots(items) }
            }
            .sheet(isPresented: $showAuthSheet) {
                ThemeHubAuthSheet(catalogURL: catalogURL, palette: palette) { _ in }
            }
        }
    }

    private func performPublish() async {
        guard let pack = selectedPack else { return }
        isUploading = true
        errorMessage = nil
        defer { isUploading = false }
        do {
            let published = try await store.publishOrPushLocalPack(
                pack: pack,
                themeManager: themeManager,
                catalogURL: catalogURL,
                tags: tagsText,
                changelog: changelog,
                existingRemoteID: matchingRemoteID,
                includePosterPreview: includePosterPreview,
                extraPreviewImages: extraPreviewJPEGs
            )
            let action = matchingRemoteID != nil ? "已推送更新至 v\(published.revision)" : "v\(published.revision) 已发布上线"
            onPublished("主题「\(published.name)」\(action)！")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadPickedScreenshots(_ items: [PhotosPickerItem]) async {
        var out: [Data] = []
        for item in items.prefix(3) {
            guard let raw = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: raw) else { continue }
            let resized = Self.downscaledScreenshot(image, maxDimension: 1280)
            if let jpeg = resized.jpegData(compressionQuality: 0.80), jpeg.count <= 2 * 1024 * 1024 {
                out.append(jpeg)
            }
        }
        extraPreviewJPEGs = out
    }

    private static func downscaledScreenshot(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let target = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

/// Embedded Likes + Comments section for `ThemeOnlineDetailSheet`.
struct ThemeHubSocialDetailSection: View {
    let item: ThemeStoreCatalogItem
    let catalogURL: String
    let palette: AppSkinPalette

    @State private var store = ThemeStoreClient.shared
    @State private var liked: Bool = false
    @State private var likesCount: Int = 0
    @State private var comments: [ThemeStoreComment] = []
    @State private var draft: String = ""
    @State private var busyLike: Bool = false
    @State private var busyComment: Bool = false
    @State private var feedback: String?
    @State private var showAuthSheet: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    Task { await handleLikeTap() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: liked ? "heart.fill" : "heart")
                        Text(liked ? "已收藏 (\(likesCount))" : "点赞收藏 (\(likesCount))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                    }
                    .foregroundStyle(liked ? palette.primaryButtonFg : palette.inkPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(liked ? palette.accent : palette.cardElevated, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(busyLike)

                Spacer()

                Text("评论 \(comments.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
            }

            HStack(spacing: 8) {
                TextField(store.hubUser != nil ? "写一条评论…" : "登录后可发表评论", text: $draft)
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .disabled(store.hubUser == nil || busyComment)

                Button {
                    Task { await handlePostComment() }
                } label: {
                    Text(store.hubUser == nil ? "登录" : (busyComment ? "…" : "发送"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(busyComment)
            }

            if let feedback {
                Text(feedback)
                    .font(.caption2)
                    .foregroundStyle(palette.accent)
            }

            if comments.isEmpty {
                Text("暂无评论，欢迎留下配色体验或建议。")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
            } else {
                ForEach(comments.prefix(20)) { c in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(c.authorName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Spacer()
                            if let me = store.hubUser, me.id == c.userId || me.role == "admin" {
                                Button("删除", role: .destructive) {
                                    Task {
                                        try? await store.deleteComment(themeID: item.id, commentID: c.id, catalogURL: catalogURL)
                                        comments.removeAll { $0.id == c.id }
                                    }
                                }
                                .font(.caption2)
                            }
                        }
                        Text(c.body)
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
        .onAppear {
            likesCount = item.likesCount ?? 0
            liked = item.likedByMe ?? false
        }
        .task {
            async let loadedComments = store.fetchComments(themeID: item.id, catalogURL: catalogURL)
            async let detail = store.fetchThemeDetail(id: item.id, catalogURL: catalogURL)
            await store.fetchHubCurrentUser(catalogURL: catalogURL)
            comments = await loadedComments
            if let d = await detail {
                likesCount = d.theme.likesCount ?? likesCount
                liked = d.theme.likedByMe ?? liked
            }
        }
        .sheet(isPresented: $showAuthSheet) {
            ThemeHubAuthSheet(catalogURL: catalogURL, palette: palette) { _ in }
        }
    }

    private func handleLikeTap() async {
        guard store.hubUser != nil else {
            showAuthSheet = true
            return
        }
        busyLike = true
        feedback = nil
        defer { busyLike = false }
        do {
            let res = try await store.toggleLike(themeID: item.id, catalogURL: catalogURL)
            liked = res.liked
            likesCount = res.likesCount
        } catch {
            feedback = error.localizedDescription
        }
    }

    private func handlePostComment() async {
        guard store.hubUser != nil else {
            showAuthSheet = true
            return
        }
        let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else {
            feedback = "评论至少需要 2 个字"
            return
        }
        busyComment = true
        feedback = nil
        defer { busyComment = false }
        do {
            let posted = try await store.postComment(themeID: item.id, body: clean, catalogURL: catalogURL)
            comments.insert(posted, at: 0)
            draft = ""
        } catch {
            feedback = error.localizedDescription
        }
    }
}

/// Interactive pre-install Light/Dark theme color & typography specimen rendered from `previewManifest`.
struct ThemeHubLivePreviewCard: View {
    let item: ThemeStoreCatalogItem
    let palette: AppSkinPalette

    @State private var previewDark = false

    private static func resolvedColor(_ hex: String, fallback: Color) -> Color {
        UIColor(hexString: hex).map(Color.init(uiColor:)) ?? fallback
    }

    private var fallbackPreviewPalette: AppSkinPalette {
        AppSkinPalette.palette(for: .pureGlass, colorScheme: previewDark ? .dark : .light)
    }

    private var bgColor: Color {
        let hex = previewDark
            ? (item.previewManifest?.darkBg ?? item.canvasDarkHex ?? "#141518")
            : (item.previewManifest?.lightBg ?? item.canvasLightHex ?? "#F7F5F0")
        return Self.resolvedColor(hex, fallback: fallbackPreviewPalette.canvasTop)
    }

    private var paperColor: Color {
        let hex = previewDark
            ? (item.previewManifest?.darkPaper ?? item.previewManifest?.darkBg ?? item.canvasDarkHex ?? "#1C1D21")
            : (item.previewManifest?.lightPaper ?? item.previewManifest?.lightBg ?? item.canvasLightHex ?? "#FDFBF7")
        return Self.resolvedColor(hex, fallback: fallbackPreviewPalette.cardSurface)
    }

    private var inkColor: Color {
        let hex = previewDark
            ? (item.previewManifest?.darkInk ?? "#ECE7DF")
            : (item.previewManifest?.lightInk ?? "#241E18")
        return Self.resolvedColor(hex, fallback: fallbackPreviewPalette.inkPrimary)
    }

    private var accentColor: Color {
        let hex = previewDark
            ? (item.previewManifest?.darkAccent ?? item.accentHex ?? "#D8704D")
            : (item.previewManifest?.lightAccent ?? item.accentHex ?? "#B43E32")
        return Self.resolvedColor(hex, fallback: palette.accent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("安装前日 / 夜配色预览", systemImage: "eye")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkSecondary)
                Spacer()
                Picker("模式", selection: $previewDark) {
                    Text("浅色").tag(false)
                    Text("深色").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 112)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(accentColor)
                        .frame(width: 4, height: 18)
                    Text("第十二章 · 夜雨听禅")
                        .font(.bookSerif(size: 14, weight: .bold))
                        .foregroundStyle(inkColor)
                    Spacer()
                    if let iconCount = item.previewManifest?.iconCount, iconCount > 0 {
                        Text("\(iconCount) 枚图标")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(accentColor.opacity(0.15), in: Capsule())
                    }
                }

                Text("檐角雨滴顺着青瓦落下，案头一盏孤灯映出宣纸微暖的纹路。书页轻翻间，字距与留白都恰到好处。")
                    .font(.bookSerif(size: 13))
                    .foregroundStyle(inkColor.opacity(0.88))
                    .lineSpacing(4)

                HStack(spacing: 8) {
                    Circle().fill(bgColor).frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(inkColor.opacity(0.25), lineWidth: 0.7))
                    Circle().fill(paperColor).frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(inkColor.opacity(0.25), lineWidth: 0.7))
                    Circle().fill(accentColor).frame(width: 14, height: 14)
                    Spacer()
                    Text(item.previewManifest?.hasWallpaper == true ? "含自定义壁纸" : "纯色清朗画布")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(inkColor.opacity(0.65))
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(paperColor)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(accentColor.opacity(0.25), lineWidth: 1)
                    )
            )
            .padding(6)
            .background(bgColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(14)
        .groupedStudyCard(palette)
    }
}
