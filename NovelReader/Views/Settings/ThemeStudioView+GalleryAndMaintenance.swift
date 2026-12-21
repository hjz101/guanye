import SwiftData
import SwiftUI
import UIKit

extension ThemeStudioView {

    // MARK: - Lock-Screen Large Theme Card (Tap to Reveal Apply / Edit Liquid Glass Popover)

    func lockScreenThemeCard(for pack: ThemePack, width: CGFloat, height: CGFloat) -> some View {
        let isGlobalActive = (activeGlobalPack.id == pack.id)
        let isReaderDedicated = (themeManager.readerPack?.id == pack.id)
        let isScopeActive = (selectedScope == .global) ? isGlobalActive : (activeReaderPack.id == pack.id)
        let isExpanded = (expandedCardPackID == pack.id)
        let cardPalette = themeManager.compiledSnapshot(for: pack).appearance(for: colorScheme).palette
        let bgFilename = pack.chrome.resolvedBackgroundImageFilename(isDark: colorScheme == .dark)

        return ZStack {
            // Card Background Canvas (Wallpaper or Native Gradient)
            LinearGradient(
                colors: [cardPalette.canvasTop, cardPalette.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let bgFilename, !bgFilename.isEmpty {
                ThemeBlurredBackdropView(
                    filename: bgFilename,
                    blurRadius: pack.chrome.backgroundBlur,
                    assetStore: themeManager.assetStore
                )
                .frame(width: width, height: height)
                .clipped()
                cardPalette.canvasTop.opacity(min(max(pack.chrome.backgroundOverlayOpacity * 0.65, 0.08), 0.72))
            }

            // Subtle top specular highlight for depth & Liquid Glass clarity
            LinearGradient(
                colors: [
                    Color.white.opacity(colorScheme == .dark ? 0.08 : 0.28),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .center
            )
            .allowsHitTesting(false)

            // Main Content Layer
            VStack(spacing: 12) {
                // Header: Title + Status Pills
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        if themeManager.isPackPinned(pack.id) {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(cardPalette.accent)
                                .padding(5)
                                .background(cardPalette.cardSurface.opacity(0.9), in: Circle())
                        }
                        if isGlobalActive {
                            badgePill("全局使用中", accent: cardPalette.accent, fg: cardPalette.primaryButtonFg)
                        }
                        if isReaderDedicated {
                            badgePill("阅读专属", accent: cardPalette.inkPrimary, fg: cardPalette.canvasTop)
                        }
                        if !isGlobalActive && !isReaderDedicated {
                            badgePill(pack.isBuiltIn ? "官方" : "自定义", accent: cardPalette.cardSurface.opacity(0.88), fg: cardPalette.inkSecondary)
                        }
                        Spacer(minLength: 4)
                        Text(pack.chrome.glassStyle.displayName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(cardPalette.inkSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .liquidGlassSurface(cardPalette, in: Capsule(), interactive: false)
                    }

                    Text(pack.name)
                        .font(.appTitle(size: 21, weight: .bold, palette: cardPalette))
                        .foregroundStyle(cardPalette.inkPrimary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Dual Live Mini Showcase: Left Reader Specimen + Right Mini Bookshelf
                HStack(spacing: 10) {
                    ThemePaperSpecimenView(
                        pack: pack,
                        colorScheme: colorScheme,
                        assetStore: themeManager.assetStore,
                        compact: false
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(cardPalette.cardBorder, lineWidth: 0.7)
                    )

                    miniBookshelfShowcase(for: pack, palette: cardPalette)
                        .frame(width: max(84, width * 0.34))
                        .frame(maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(cardPalette.cardBorder, lineWidth: 0.7)
                        )
                }
                .frame(maxHeight: .infinity)

                // Footer Hint or Swatches
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Circle().fill(cardPalette.accent).frame(width: 10, height: 10)
                        Circle().fill(cardPalette.cardSurface).frame(width: 10, height: 10)
                            .overlay(Circle().strokeBorder(cardPalette.cardBorder, lineWidth: 0.6))
                        if let pair = pack.readerPaper.resolvedPaperHexPair(isDark: colorScheme == .dark),
                           let ui = UIColor(hexString: pair.backgroundHex) {
                            Circle().fill(Color(uiColor: ui)).frame(width: 10, height: 10)
                                .overlay(Circle().strokeBorder(cardPalette.cardBorder, lineWidth: 0.6))
                        }
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        Image(systemName: "hand.tap")
                            .font(.system(size: 10, weight: .semibold))
                        Text(isExpanded ? "轻点收起" : "点按应用或编辑")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(cardPalette.inkSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .liquidGlassSurface(cardPalette, in: Capsule(), interactive: false)
                }
            }
            .padding(16)

            // Floating Liquid Glass Action Overlay when Card is Tapped
            if isExpanded {
                VStack {
                    Spacer()
                    VStack(spacing: 10) {
                        Button {
                            activatePack(pack, for: selectedScope)
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                expandedCardPackID = nil
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isScopeActive ? "checkmark.circle.fill" : "sparkles")
                                Text(selectedScope == .global
                                     ? (isGlobalActive ? "已是当前全局主题" : "应用为全局主题")
                                     : (isReaderDedicated ? "已是当前阅读主题" : "应用为阅读主题"))
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(LiquidGlassProminentButtonStyle(palette: cardPalette))

                        Button {
                            if pack.isBuiltIn {
                                cloneAndEdit(pack)
                            } else {
                                openEditor(pack)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "pencil")
                                Text(pack.isBuiltIn ? "复制并编辑主题" : "编辑主题")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(LiquidGlassCapsuleButtonStyle(palette: cardPalette))

                        HStack(spacing: 0) {
                            overlayMiniAction("复制", icon: "doc.on.doc", palette: cardPalette) {
                                cloneAndEdit(pack)
                            }
                            overlayMiniAction("导出", icon: "square.and.arrow.up", palette: cardPalette) {
                                expandedCardPackID = nil
                                exportPack(pack)
                            }
                            overlayMiniAction("色卡海报", icon: "photo.artframe", palette: cardPalette) {
                                expandedCardPackID = nil
                                exportPoster(pack)
                            }
                            overlayMiniAction("收录素材", icon: "square.stack.3d.up", palette: cardPalette) {
                                let count = themeManager.collectAssetsIntoLibrary(from: pack)
                                expandedCardPackID = nil
                                statusBanner = count > 0
                                    ? "已将「\(pack.name)」的 \(count) 项素材收录进素材库"
                                    : "该主题无新图片素材可收录"
                            }
                            if !pack.isBuiltIn {
                                overlayMiniAction("删除", icon: "trash", palette: cardPalette, isDestructive: true) {
                                    expandedCardPackID = nil
                                    packPendingDelete = pack
                                }
                            } else {
                                overlayMiniAction("预览", icon: "eye", palette: cardPalette) {
                                    expandedCardPackID = nil
                                    previewingPack = pack
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                    .padding(14)
                    .liquidGlassSurface(cardPalette, in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
                    .padding(12)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(
                    isScopeActive ? cardPalette.accent : cardPalette.cardBorder,
                    lineWidth: isScopeActive ? 2.2 : 0.9
                )
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.10), radius: 16, y: 8)
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onTapGesture {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                if centeredPackID != pack.id {
                    centeredPackID = pack.id
                }
                expandedCardPackID = (expandedCardPackID == pack.id) ? nil : pack.id
            }
        }
        .contextMenu {
            packContextActions(for: pack)
        }
    }

    // MARK: - 2-Column Grid Overview Compact Theme Card

    func compactGridThemeCard(for pack: ThemePack) -> some View {
        let isGlobalActive = (activeGlobalPack.id == pack.id)
        let isReaderDedicated = (themeManager.readerPack?.id == pack.id)
        let isScopeActive = (selectedScope == .global) ? isGlobalActive : (activeReaderPack.id == pack.id)
        let isPinned = themeManager.isPackPinned(pack.id)
        let cardPalette = themeManager.compiledSnapshot(for: pack).appearance(for: colorScheme).palette

        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                ThemePaperSpecimenView(
                    pack: pack,
                    colorScheme: colorScheme,
                    assetStore: themeManager.assetStore,
                    compact: true
                )
                .frame(height: 122)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                HStack(spacing: 4) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(cardPalette.accent)
                            .padding(5)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    if isScopeActive {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(cardPalette.accent)
                            .background(Circle().fill(cardPalette.cardSurface))
                    }
                }
                .padding(7)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(pack.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(cardPalette.inkPrimary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Circle().fill(cardPalette.accent).frame(width: 7, height: 7)
                    Text(pack.isBuiltIn ? "官方" : "自定义")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(cardPalette.inkMuted)
                    Spacer()
                    if isGlobalActive {
                        Text("全局")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(cardPalette.accent)
                    } else if isReaderDedicated {
                        Text("阅读")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(cardPalette.accent)
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(8)
        .background(
            LinearGradient(
                colors: [cardPalette.canvasTop, cardPalette.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isScopeActive ? cardPalette.accent : cardPalette.cardBorder, lineWidth: isScopeActive ? 2 : 0.7)
        )
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture {
            activatePack(pack, for: selectedScope)
            centeredPackID = pack.id
        }
        .contextMenu {
            packContextActions(for: pack)
        }
    }

    private func overlayMiniAction(
        _ title: String,
        icon: String,
        palette: AppSkinPalette,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(isDestructive ? palette.destructiveInk : palette.inkPrimary)
            .frame(maxWidth: .infinity, minHeight: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func miniBookshelfShowcase(for pack: ThemePack, palette cardPalette: AppSkinPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("书架")
                    .font(.appTitle(size: 11, weight: .bold, palette: cardPalette))
                    .foregroundStyle(cardPalette.inkPrimary)
                Spacer()
                ThemeSlotIconView(slot: .tabSearch, size: 9, weight: .semibold, explicitPack: pack)
                    .foregroundStyle(cardPalette.accent)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 6) {
                ForEach(0..<4, id: \.self) { idx in
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(idx == 0 ? cardPalette.accent.opacity(0.26) : cardPalette.cardElevated)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(cardPalette.cardBorder, lineWidth: 0.5)
                        )
                        .frame(height: 36)
                }
            }

            Spacer(minLength: 2)

            HStack(spacing: 0) {
                ForEach([ThemeIconSlot.tabBookshelf, .tabDiscover, .tabJournal, .tabSettings], id: \.self) { slot in
                    ThemeSlotIconView(slot: slot, size: 9, weight: .semibold, explicitPack: pack)
                        .foregroundStyle(slot == .tabBookshelf ? cardPalette.accent : cardPalette.inkMuted)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 5)
            .liquidGlassSurface(cardPalette, in: Capsule(), interactive: false)
        }
        .padding(8)
        .background(cardPalette.cardSurface.opacity(0.92))
    }

    func statusNoticeBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(palette.accent)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.inkPrimary)
            Spacer(minLength: 4)
            Button {
                withAnimation(.easeOut(duration: 0.16)) { statusBanner = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(palette.inkMuted)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .studyCard(palette, cornerRadius: 14)
    }

    private func badgePill(_ text: String, accent: Color, fg: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(accent, in: Capsule())
    }

    @ViewBuilder
    private func packContextActions(for pack: ThemePack) -> some View {
        Button {
            withAnimation(AppMotion.snappy) {
                themeManager.togglePinPack(pack.id)
                statusBanner = themeManager.isPackPinned(pack.id)
                    ? "已置顶收藏主题「\(pack.name)」"
                    : "已取消置顶「\(pack.name)」"
            }
        } label: {
            Label(
                themeManager.isPackPinned(pack.id) ? "取消置顶收藏" : "置顶收藏",
                systemImage: themeManager.isPackPinned(pack.id) ? "pin.slash" : "pin"
            )
        }

        Divider()

        Button {
            activatePack(pack, for: .global)
        } label: {
            Label("设为全局界面主题", systemImage: "iphone")
        }

        Button {
            activatePack(pack, for: .reader)
        } label: {
            Label("设为阅读专属主题", systemImage: "book.pages")
        }

        Divider()

        if !pack.isBuiltIn {
            Button {
                openEditor(pack)
            } label: {
                Label("编辑主题", systemImage: "slider.horizontal.3")
            }
        }

        Button {
            cloneAndEdit(pack)
        } label: {
            Label("复制并定制", systemImage: "doc.on.doc")
        }

        Button {
            previewingPack = pack
        } label: {
            Label("全屏预览", systemImage: "eye")
        }

        Divider()

        Button {
            exportPack(pack)
        } label: {
            Label("导出 .qtheme 主题包", systemImage: "square.and.arrow.up")
        }

        Button {
            exportTypographyPreset(pack)
        } label: {
            Label("导出阅读排版预设 (.qipreset)", systemImage: "textformat.size")
        }

        Button {
            exportPoster(pack)
        } label: {
            Label("生成色卡预览海报", systemImage: "photo.artframe")
        }

        Button {
            copyShareCode(pack)
        } label: {
            Label("复制轻主题口令", systemImage: "doc.on.clipboard")
        }

        if !pack.isBuiltIn {
            Divider()
            Button(role: .destructive) {
                packPendingDelete = pack
            } label: {
                Label("删除主题", systemImage: "trash")
            }
        }
    }

    // MARK: - Actions

    func activatePack(_ pack: ThemePack, for scope: ThemeTargetScope) {
        withAnimation(.easeInOut(duration: 0.2)) {
            switch scope {
            case .global:
                if themeManager.autoSwitchDayNightPacks {
                    if colorScheme == .dark {
                        themeManager.nightPackID = pack.id
                    } else {
                        themeManager.dayPackID = pack.id
                    }
                }
                themeManager.selectPack(pack.id)
                settings.appSkin = pack.baseSkin
                if themeManager.readerPackID == nil {
                    if pack.readerPaper.linkPaperColors {
                        settings.followThemePaperColors = true
                    }
                    settings.applyTypographyPresetIfAllowed(pack.typographyPreset)
                }
                statusBanner = "已启用全局主题「\(pack.name)」"

            case .reader:
                themeManager.selectReaderPack(pack.id)
                if pack.readerPaper.linkPaperColors {
                    settings.followThemePaperColors = true
                }
                settings.applyTypographyPresetIfAllowed(pack.typographyPreset)
                statusBanner = "已将阅读专属主题设为「\(pack.name)」"
            }
        }
    }

    func createCustomPackFromFocused() {
        do {
            let created = try themeManager.duplicatePack(
                focusedPack,
                name: "我的主题 \(themeManager.customPacks.count + 1)",
                activateGlobal: selectedScope != .reader
            )
            if selectedScope == .reader {
                themeManager.selectReaderPack(created.id)
            } else {
                settings.appSkin = created.baseSkin
            }
            storageBytes = themeManager.assetStorageBytes()
            openEditor(created)
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    func cloneAndEdit(_ pack: ThemePack) {
        do {
            let cloned = try themeManager.duplicatePack(pack, activateGlobal: selectedScope != .reader)
            if selectedScope == .reader {
                themeManager.selectReaderPack(cloned.id)
            } else {
                settings.appSkin = cloned.baseSkin
            }
            storageBytes = themeManager.assetStorageBytes()
            openEditor(cloned)
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    func exportPack(_ pack: ThemePack) {
        let launchStore = LaunchAnimationStore.shared
        let loadingStore = LoadingAnimationStore.shared
        let widgetStore = JournalWidgetStore.shared
        let hasSplashOption = launchStore.boundAnimationID(forThemePackID: pack.id) != nil
            || !launchStore.customItems.isEmpty
        let hasLoaderOption = loadingStore.boundAnimationID(forThemePackID: pack.id) != nil
            || !loadingStore.customItems.isEmpty
        let hasCustomWidgets = widgetStore.customWidgets.contains(where: { !$0.isBuiltInTemplate })
        let hasCustomFonts = !CustomFontManager.listImportedFonts().isEmpty

        if hasSplashOption || hasLoaderOption || hasCustomWidgets || hasCustomFonts {
            packPendingExport = pack
            return
        }
        do {
            exportItem = ShareableURL(url: try themeManager.exportPackArchive(pack))
        } catch {
            statusBanner = "导出失败：\(error.localizedDescription)"
        }
    }

    func exportTypographyPreset(_ pack: ThemePack) {
        do {
            let typography = pack.typographyPreset ?? settings.currentTypographyPreset()
            let url = try ThemeArchiveService.exportTypographyPreset(
                name: pack.name,
                typography: typography,
                readerPaper: pack.readerPaper,
                isDark: colorScheme == .dark,
                assetStore: themeManager.assetStore
            )
            exportItem = ShareableURL(url: url)
            statusBanner = "已导出「\(pack.name)」阅读排版预设 (.qipreset)"
        } catch {
            statusBanner = "排版预设导出失败：\(error.localizedDescription)"
        }
    }

    func exportPoster(_ pack: ThemePack) {
        if let url = ThemePosterRenderer.renderPosterPNGURL(for: pack, assetStore: themeManager.assetStore) {
            exportItem = ShareableURL(url: url)
        } else {
            statusBanner = "色卡海报生成失败"
        }
    }

    func copyShareCode(_ pack: ThemePack) {
        do {
            let code = try themeManager.exportShareCode(pack)
            UIPasteboard.general.string = code
            statusBanner = "已复制「\(pack.name)」主题口令（不含图片，完整分享请导出 .qtheme）"
        } catch {
            statusBanner = "口令生成失败：\(error.localizedDescription)"
        }
    }

    func importFromClipboardCode() {
        guard let text = UIPasteboard.general.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            statusBanner = "剪贴板为空，请先复制主题口令、JSON 或动效包"
            return
        }
        do {
            if let extracted = ThemeManager.extractJSONObjectString(from: text),
               let jsonData = extracted.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
               obj["schemaVersion"] != nil,
               let kindRaw = obj["kind"] as? String {
                let isThemeLike = obj["chrome"] != nil || obj["readerPaper"] != nil || obj["baseSkin"] != nil
                if !isThemeLike {
                    let isLoader = kindRaw == LoadingAnimationKind.customSticker.rawValue
                        || kindRaw == LoadingAnimationKind.systemSpinner.rawValue
                        || kindRaw == LoadingAnimationKind.builtInFlipBook.rawValue
                        || kindRaw == LoadingAnimationKind.builtInInkDots.rawValue
                        || kindRaw == LoadingAnimationKind.builtInOrbitRing.rawValue
                        || obj["stickerMotion"] != nil
                    let isLaunch = kindRaw == LaunchAnimationKind.video.rawValue
                        || kindRaw == LaunchAnimationKind.builtInPageTurn.rawValue
                        || kindRaw == LaunchAnimationKind.builtInLiquidRipple.rawValue
                        || kindRaw == LaunchAnimationKind.builtInInkWash.rawValue
                        || obj["suggestedDuration"] != nil
                        || obj["tagline"] != nil
                        || (obj["htmlContent"] as? String)?.contains("{{appName}}") == true

                    if isLaunch && !isLoader {
                        let item = try LaunchAnimationStore.shared.importPackageData(jsonData)
                        LaunchAnimationStore.shared.activeAnimationID = item.id
                        statusBanner = "已识别并导入启动动画「\(item.name)」"
                        return
                    } else if isLoader || LoadingAnimationKind(rawValue: kindRaw) != nil {
                        let item = try LoadingAnimationStore.shared.importPackageData(jsonData)
                        LoadingAnimationStore.shared.activeAnimationID = item.id
                        statusBanner = "已识别并导入加载动画「\(item.name)」"
                        return
                    }
                }
            }

            stagedImport = try themeManager.stageImportShareCode(text)
        } catch {
            statusBanner = "导入失败：\(error.localizedDescription)"
        }
    }

    func exportAllCustomThemesCollection() {
        do {
            let url = try ThemeCollectionArchiveService.exportCollection(
                packs: themeManager.customPacks,
                assetStore: themeManager.assetStore
            )
            exportItem = ShareableURL(url: url)
            statusBanner = "已打包导出 \(themeManager.customPacks.count) 套自定义主题合集（已去重共享素材）"
        } catch {
            statusBanner = "合集导出失败：\(error.localizedDescription)"
        }
    }

    func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            statusBanner = "文件选择失败：\(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let ext = url.pathExtension.lowercased()
                if ext == "qthemeset" {
                    let importedPacks = try ThemeCollectionArchiveService.importCollection(from: url, assetStore: themeManager.assetStore)
                    var added = 0
                    for pack in importedPacks.reversed() {
                        if themeManager.updatePack(pack, pruneOrphans: false) {
                            added += 1
                        }
                    }
                    if let first = importedPacks.first {
                        centeredPackID = first.id
                    }
                    storageBytes = themeManager.assetStorageBytes()
                    statusBanner = added > 0 ? "已批量导入 \(added) 套主题合集" : "合集包内未发现可导入的主题"
                } else if ext == "json" {
                    let data = try Data(contentsOf: url)
                    stagedImport = try themeManager.stageImportPackJSON(data)
                } else {
                    stagedImport = try themeManager.stageImportArchiveBundle(from: url)
                }
            } catch {
                statusBanner = "主题包解析失败：\(error.localizedDescription)"
            }
        }
    }

    func commitStagedImport(_ staged: ThemeManager.StagedThemeImport, options: ThemeImportCommitOptions) {
        do {
            let shouldActivateGlobal = options.applyThemeNow && selectedScope != .reader
            let imported = try themeManager.commitStagedImport(
                staged,
                customName: options.customName,
                activateGlobal: shouldActivateGlobal
            )
            if !staged.importedFontNames.isEmpty || !staged.importedFonts.isEmpty {
                settings.refreshImportedFonts()
                AppGlobalFontStore.shared.refreshImportedFonts()
            }
            if options.applyThemeNow {
                if selectedScope == .reader {
                    themeManager.selectReaderPack(imported.id)
                } else {
                    settings.appSkin = imported.baseSkin
                }
                settings.applyTypographyPresetIfAllowed(imported.typographyPreset, includeFont: false)
                centeredPackID = imported.id
            }

            var fontChanges: [String] = []
            if let readerPS = options.applyFontToReaderPSName, !readerPS.isEmpty {
                settings.customFontPostScriptName = readerPS
                fontChanges.append("阅读字体")
            }
            if let globalPS = options.applyFontToGlobalPSName, !globalPS.isEmpty {
                AppGlobalFontStore.shared.selectCustomFont(postScriptName: globalPS)
                fontChanges.append("全局字体")
            }

            storageBytes = themeManager.assetStorageBytes()
            let fontSuffix = fontChanges.isEmpty ? "" : "，已应用为\(fontChanges.joined(separator: "与"))"
            if options.applyThemeNow {
                if let extras = staged.extrasSummaryText {
                    statusBanner = "已保存并启用主题包「\(imported.name)」（含 \(extras)）\(fontSuffix)"
                } else {
                    statusBanner = "已保存并启用主题「\(imported.name)」\(fontSuffix)"
                }
            } else {
                if let extras = staged.extrasSummaryText {
                    statusBanner = "已仅导入主题包「\(imported.name)」（未启用，含 \(extras)）\(fontSuffix)"
                } else {
                    statusBanner = "已仅导入主题「\(imported.name)」（未启用）\(fontSuffix)"
                }
            }
        } catch {
            statusBanner = "主题入库失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - Unified .qtheme Bundle Export Sheet

struct ThemeBundleExportSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager

    let pack: ThemePack
    let onExport: (ThemeArchiveExportBundle) -> Void

    @State private var launchStore = LaunchAnimationStore.shared
    @State private var loadingStore = LoadingAnimationStore.shared
    @State private var widgetStore = JournalWidgetStore.shared

    @State private var selectedSplashID: String?
    @State private var selectedLoaderID: String?
    @State private var selectedWidgetIDs: Set<String> = []
    @State private var selectedFontPSNames: Set<String> = []
    @State private var initialized = false

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var userWidgets: [JournalWidgetDefinition] {
        widgetStore.customWidgets.filter { !$0.isBuiltInTemplate }
    }

    private var importedFonts: [ImportedFont] {
        CustomFontManager.listImportedFonts()
    }

    private var splashChoices: [LaunchAnimationItem] {
        var list = launchStore.customItems
        if let boundID = launchStore.boundAnimationID(forThemePackID: pack.id),
           let bound = launchStore.item(forID: boundID),
           !list.contains(where: { $0.id == bound.id }) {
            list.insert(bound, at: 0)
        }
        return list
    }

    private var loaderChoices: [LoadingAnimationItem] {
        var list = loadingStore.customItems
        if let boundID = loadingStore.boundAnimationID(forThemePackID: pack.id),
           let bound = loadingStore.item(forID: boundID),
           !list.contains(where: { $0.id == bound.id }) {
            list.insert(bound, at: 0)
        }
        return list
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: "shippingbox.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.accent)
                            Text("完整 .qtheme 主题包")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                        }
                        Text("已自动包含「\(pack.name)」的配色、排版、双模壁纸、底纹与自定义图标。勾选需要一并打包的附加资源：")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .groupedStudyCard(palette)

                    if !splashChoices.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("启动动画")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                            Picker("启动动画", selection: $selectedSplashID) {
                                Text("不打包").tag(String?.none)
                                ForEach(splashChoices) { item in
                                    Text(item.name).tag(Optional(item.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(palette.accent)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .groupedStudyCard(palette)
                    }

                    if !loaderChoices.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("加载动画")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                            Picker("加载动画", selection: $selectedLoaderID) {
                                Text("不打包").tag(String?.none)
                                ForEach(loaderChoices) { item in
                                    Text(item.name).tag(Optional(item.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(palette.accent)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .groupedStudyCard(palette)
                    }

                    if !userWidgets.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("自定义手帐小组件（\(selectedWidgetIDs.count)/\(userWidgets.count)）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                            ForEach(userWidgets) { widget in
                                Toggle(isOn: Binding(
                                    get: { selectedWidgetIDs.contains(widget.id) },
                                    set: { on in
                                        if on { selectedWidgetIDs.insert(widget.id) } else { selectedWidgetIDs.remove(widget.id) }
                                    }
                                )) {
                                    Text(widget.name)
                                        .font(.subheadline)
                                        .foregroundStyle(palette.inkPrimary)
                                }
                                .tint(palette.accent)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .groupedStudyCard(palette)
                    }

                    if !importedFonts.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("自定义阅读字体（\(selectedFontPSNames.count)/\(importedFonts.count)）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)
                            ForEach(importedFonts) { font in
                                Toggle(isOn: Binding(
                                    get: { selectedFontPSNames.contains(font.postScriptName) },
                                    set: { on in
                                        if on { selectedFontPSNames.insert(font.postScriptName) } else { selectedFontPSNames.remove(font.postScriptName) }
                                    }
                                )) {
                                    Text(font.displayName)
                                        .font(.subheadline)
                                        .foregroundStyle(palette.inkPrimary)
                                }
                                .tint(palette.accent)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .groupedStudyCard(palette)
                    }

                    Button {
                        let splashItem = selectedSplashID.flatMap { launchStore.item(forID: $0) }
                        let loaderItem = selectedLoaderID.flatMap { loadingStore.item(forID: $0) }
                        let pickedWidgets = userWidgets.filter { selectedWidgetIDs.contains($0.id) }
                        let pickedFontURLs = selectedFontPSNames.compactMap { CustomFontManager.fontFileURL(forPostScriptName: $0) }
                        let bundle = themeManager.buildExportBundle(
                            for: pack,
                            includeBoundSplash: false,
                            overrideSplashItem: splashItem,
                            includeBoundLoader: false,
                            overrideLoaderItem: loaderItem,
                            widgets: pickedWidgets,
                            fontURLs: pickedFontURLs,
                            launchStore: launchStore,
                            loadingStore: loadingStore,
                            widgetStore: widgetStore
                        )
                        onExport(bundle)
                    } label: {
                        Label("打包导出 .qtheme", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(LiquidGlassProminentButtonStyle(palette: palette))
                }
                .padding(16)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle("导出完整主题包")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
            }
            .onAppear {
                guard !initialized else { return }
                initialized = true
                if let boundSplash = launchStore.boundAnimationID(forThemePackID: pack.id) {
                    selectedSplashID = boundSplash
                } else if let active = launchStore.item(forID: launchStore.activeAnimationID), !active.isBuiltIn {
                    selectedSplashID = active.id
                }
                if let boundLoader = loadingStore.boundAnimationID(forThemePackID: pack.id) {
                    selectedLoaderID = boundLoader
                } else if let active = loadingStore.item(forID: loadingStore.activeAnimationID), !active.isBuiltIn {
                    selectedLoaderID = active.id
                }
                selectedWidgetIDs = Set(userWidgets.map(\.id))
                if let presetFont = pack.typographyPreset?.customFontPostScriptName,
                   importedFonts.contains(where: { $0.postScriptName == presetFont }) {
                    selectedFontPSNames.insert(presetFont)
                } else if !settings.customFontPostScriptName.isEmpty,
                          importedFonts.contains(where: { $0.postScriptName == settings.customFontPostScriptName }) {
                    selectedFontPSNames.insert(settings.customFontPostScriptName)
                }
            }
        }
    }
}

// MARK: - Level-2 Hub: Day/Night Automation, App Icons & Asset Maintenance

struct ThemePreferencesMaintenanceView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettingsStore.self) private var settings
    @Environment(ThemeManager.self) private var themeManager
    @Query private var books: [Book]
    @Binding var storageBytes: Int64

    @State private var currentAlternateIconName: String? = UIApplication.shared.alternateIconName
    @State private var feedbackMessage: String?

    private var availableShelfGroups: [String] {
        var set = Set(books.filter(\.isInBookshelf).map { $0.shelfGroup.trimmingCharacters(in: .whitespacesAndNewlines) })
        set.formUnion(themeManager.groupThemeBindings.keys)
        set.remove("")
        return set.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private enum AppIconOption: String, CaseIterable, Identifiable {
        case primary
        case linen = "AppIconLinen"
        case walnut = "AppIconWalnut"
        case celadon = "AppIconCeladon"

        var id: String { rawValue }
        var alternateIconName: String? { self == .primary ? nil : rawValue }

        var displayName: String {
            switch self {
            case .primary: return "默认观页"
            case .linen: return "暖麻宣纸"
            case .walnut: return "深夜胡桃"
            case .celadon: return "青瓷竹韵"
            }
        }

        var previewAssetName: String {
            switch self {
            case .primary: return "IconPreviewDefault"
            case .linen: return "IconPreviewLinen"
            case .walnut: return "IconPreviewWalnut"
            case .celadon: return "IconPreviewCeladon"
            }
        }
    }

    var body: some View {
        @Bindable var manager = themeManager
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let feedbackMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(palette.accent)
                        Text(feedbackMessage)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.inkPrimary)
                        Spacer()
                    }
                    .padding(12)
                    .studyCard(palette, cornerRadius: 14)
                }

                // 0. Bottom Tab Bar Mode (3+1 vs 4+1) & Theme Typography Switch
                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("4+1 底栏模式（显示阅读手账）")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text(settings.tabBarFourPlusOneEnabled
                                 ? "底栏显示 书架 · 发现 · 手账 · 设置 + 搜索"
                                 : "当前为 3+1 模式（书架 · 发现 · 设置 + 搜索）")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { settings.tabBarFourPlusOneEnabled },
                            set: { settings.tabBarFourPlusOneEnabled = $0 }
                        ))
                        .labelsHidden()
                        .tint(palette.accent)
                    }

                    Divider().opacity(0.3)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("切换主题时应用主题自带排版")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text("关闭时切换主题仅更换配色与装饰，保留你的个人字号与行距")
                                .font(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: Binding(
                            get: { settings.applyThemeTypographyOnSwitch },
                            set: { settings.applyThemeTypographyOnSwitch = $0 }
                        ))
                        .labelsHidden()
                        .tint(palette.accent)
                    }
                }
                .padding(16)
                .studyCard(palette, cornerRadius: 18)

                // 1. Day/Night Auto-Switch
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("日/夜自动切换全局主题", isOn: $manager.autoSwitchDayNightPacks)
                        .font(.subheadline.weight(.semibold))
                        .tint(palette.accent)

                    if manager.autoSwitchDayNightPacks {
                        Divider().opacity(0.3)

                        HStack {
                            Text("白天主题")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            Picker("白天主题", selection: $manager.dayPackID) {
                                ForEach(themeManager.allPacks) { pack in
                                    Text(pack.name).tag(pack.id)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(palette.accent)
                        }

                        HStack {
                            Text("夜间主题")
                                .font(.subheadline)
                                .foregroundStyle(palette.inkSecondary)
                            Spacer()
                            Picker("夜间主题", selection: $manager.nightPackID) {
                                ForEach(themeManager.allPacks) { pack in
                                    Text(pack.name).tag(pack.id)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(palette.accent)
                        }

                        Divider().opacity(0.3)

                        Toggle(isOn: $manager.useSolarDayNight) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("按当地日出日落自动切换")
                                    .font(.subheadline)
                                Text("今日日间窗口：\(SolarTimeCalculator.solarWindow().formattedRange)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        .tint(palette.accent)

                        Toggle("按自定义时间段切换", isOn: $manager.useScheduledDayNight)
                            .font(.subheadline)
                            .tint(palette.accent)

                        if manager.useScheduledDayNight {
                            HStack {
                                DatePicker(
                                    "夜间开始",
                                    selection: minutesBinding(
                                        get: { manager.nightStartMinutes },
                                        set: { manager.nightStartMinutes = $0 }
                                    ),
                                    displayedComponents: .hourAndMinute
                                )
                                .font(.caption)
                                Spacer(minLength: 12)
                                DatePicker(
                                    "次日结束",
                                    selection: minutesBinding(
                                        get: { manager.nightEndMinutes },
                                        set: { manager.nightEndMinutes = $0 }
                                    ),
                                    displayedComponents: .hourAndMinute
                                )
                                .font(.caption)
                            }
                        }
                    }
                }
                .padding(16)
                .studyCard(palette, cornerRadius: 18)

                // 2. App Icon Picker
                VStack(alignment: .leading, spacing: 12) {
                    Text("桌面 App 图标")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)

                    HStack(spacing: 12) {
                        ForEach(AppIconOption.allCases) { option in
                            let isSelected = (currentAlternateIconName == option.alternateIconName)
                            Button {
                                switchAppIcon(to: option)
                            } label: {
                                VStack(spacing: 6) {
                                    Image(option.previewAssetName)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 52, height: 52)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 2 : 0.7)
                                        )

                                    Text(option.displayName)
                                        .font(.caption2.weight(isSelected ? .semibold : .regular))
                                        .foregroundStyle(isSelected ? palette.accent : palette.inkSecondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
                .studyCard(palette, cornerRadius: 18)

                // 2.5 Per-Shelf-Group Automatic Theme Binding
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("按书架分组自动换肤")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("优先级：单书绑定 > 分组绑定 > 独立阅读主题 > 全局主题")
                            .font(.caption2)
                            .foregroundStyle(palette.inkMuted)
                    }

                    if availableShelfGroups.isEmpty {
                        Text("在书架为书籍设置分组后，可在此为不同分组指定专属阅读主题")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    } else {
                        ForEach(availableShelfGroups, id: \.self) { group in
                            HStack {
                                Text(group)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Picker(group, selection: Binding(
                                    get: { themeManager.boundThemePackID(forShelfGroup: group) ?? "" },
                                    set: { newVal in
                                        themeManager.bindTheme(newVal.isEmpty ? nil : newVal, forShelfGroup: group)
                                        feedbackMessage = newVal.isEmpty
                                            ? "已取消「\(group)」分组的专属主题"
                                            : "已为「\(group)」分组绑定专属主题"
                                    }
                                )) {
                                    Text("跟随默认").tag("")
                                    ForEach(themeManager.allPacks) { pack in
                                        Text(pack.name).tag(pack.id)
                                    }
                                }
                                .pickerStyle(.menu)
                                .tint(palette.accent)
                            }
                        }
                    }
                }
                .padding(16)
                .studyCard(palette, cornerRadius: 18)

                // 3. Asset Storage, Deduplication & One-Tap Compression
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("本地主题素材存储（已启用哈希去重）")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.inkPrimary)
                            Text("壁纸与自定义图标共占用 \(ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.inkMuted)
                        }
                        Spacer()
                    }
                    HStack(spacing: 8) {
                        Button("一键瘦身压缩") {
                            let res = themeManager.assetStore.compressOversizedAssets()
                            storageBytes = themeManager.assetStorageBytes()
                            feedbackMessage = res.compressedCount > 0
                                ? "已压缩 \(res.compressedCount) 张大图，节省 \(ByteCountFormatter.string(fromByteCount: res.savedBytes, countStyle: .file))"
                                : "所有壁纸体积均已处于合理范围"
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.primaryButtonFg)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(palette.primaryButtonBg, in: Capsule())
                        .buttonStyle(.plain)

                        Button("清理冗余") {
                            let removed = themeManager.pruneUnreferencedAssets()
                            storageBytes = themeManager.assetStorageBytes()
                            feedbackMessage = removed > 0
                                ? "已清理 \(removed) 个未被引用的冗余图片"
                                : "当前无冗余主题素材文件"
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(palette.accent.opacity(0.11), in: Capsule())
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .studyCard(palette, cornerRadius: 18)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("外观偏好与维护")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onAppear {
            storageBytes = themeManager.assetStorageBytes()
        }
    }

    private func minutesBinding(get: @escaping () -> Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding<Date>(
            get: {
                let mins = get()
                var comps = Calendar.current.dateComponents([.year, .month, .day], from: .now)
                comps.hour = mins / 60
                comps.minute = mins % 60
                return Calendar.current.date(from: comps) ?? .now
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                set((comps.hour ?? 0) * 60 + (comps.minute ?? 0))
            }
        )
    }

    private func switchAppIcon(to option: AppIconOption) {
        guard UIApplication.shared.supportsAlternateIcons else {
            feedbackMessage = "当前设备不支持更换桌面图标"
            return
        }
        UIApplication.shared.setAlternateIconName(option.alternateIconName) { error in
            Task { @MainActor in
                if let error {
                    feedbackMessage = "图标切换失败：\(error.localizedDescription)"
                } else {
                    currentAlternateIconName = option.alternateIconName
                    feedbackMessage = "桌面图标已切换为「\(option.displayName)」"
                }
            }
        }
    }
}
