import PhotosUI
import SwiftUI

extension ThemeEditorView {

    // MARK: - Deck Card 5: Paper Texture, Linked Colors & Dual-Mode Wallpapers (with Asset Library)

    var paperAndWallpaperDeckControls: some View {
        let lightPhotoTitle = session.draft.readerPaper.backgroundImageFilename == nil ? "日间相册" : "换日间图"
        let darkPhotoTitle = session.draft.readerPaper.darkBackgroundImageFilename == nil ? "夜间相册" : "换夜间图"
        let pickerPalette = editorChromePalette

        return VStack(spacing: 12) {
            // 1. Procedural Paper Texture
            VStack(alignment: .leading, spacing: 10) {
                Text("内置程序化纸纹（零体积 · 120Hz 流畅）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkMuted)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], spacing: 8) {
                    ForEach(ReaderPaperTexture.allCases) { tex in
                        let selected = (session.draft.readerPaper.texture == tex)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                session.draft.readerPaper.texture = tex
                            }
                        } label: {
                            Text(tex.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if session.draft.readerPaper.texture != .none {
                    labeledSlider("纸纹清晰度", valueText: "\(themeSafeInt(session.draft.readerPaper.textureIntensity * 100))%") {
                        Slider(value: $session.draft.readerPaper.textureIntensity, in: 0.15...1.0, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }
                }
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // 2. Linked Reader Paper Colors
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $session.draft.readerPaper.linkPaperColors) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("联动阅读正文纸张配色")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                        Text("应用主题时同步切换日/夜纸色与墨色")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.inkMuted)
                    }
                }
                .tint(editorChromePalette.accent)
                .onChange(of: session.draft.readerPaper.linkPaperColors) { _, enabled in
                    if enabled {
                        if session.draft.readerPaper.lightBackgroundHex == nil { session.draft.readerPaper.lightBackgroundHex = "#F6EFE2" }
                        if session.draft.readerPaper.lightTextHex == nil { session.draft.readerPaper.lightTextHex = "#2C241B" }
                        if session.draft.readerPaper.darkBackgroundHex == nil { session.draft.readerPaper.darkBackgroundHex = "#181512" }
                        if session.draft.readerPaper.darkTextHex == nil { session.draft.readerPaper.darkTextHex = "#CEC5B8" }
                    }
                }

                if session.draft.readerPaper.linkPaperColors {
                    Divider().opacity(0.3)
                    optionalColorPickerRow(
                        title: "日间纸张底色",
                        hex: $session.draft.readerPaper.lightBackgroundHex,
                        fallbackColor: ReaderTheme.paper.backgroundColor
                    )
                    optionalColorPickerRow(
                        title: "日间正文墨色",
                        hex: $session.draft.readerPaper.lightTextHex,
                        fallbackColor: ReaderTheme.paper.textColor
                    )
                    contrastAuditBanner(
                        modeLabel: "日间",
                        bgHex: session.draft.readerPaper.lightBackgroundHex ?? "#F6EFE2",
                        textHex: session.draft.readerPaper.lightTextHex ?? "#2C241B"
                    ) { fixedHex in
                        session.draft.readerPaper.lightTextHex = fixedHex
                        feedbackNotice = "已优化日间护眼正文墨色（对比度 ≥ 7:1）"
                    }

                    Divider().opacity(0.3)
                    optionalColorPickerRow(
                        title: "夜间纸张底色",
                        hex: $session.draft.readerPaper.darkBackgroundHex,
                        fallbackColor: ReaderTheme.dark.backgroundColor
                    )
                    optionalColorPickerRow(
                        title: "夜间正文墨色",
                        hex: $session.draft.readerPaper.darkTextHex,
                        fallbackColor: ReaderTheme.dark.textColor
                    )
                    contrastAuditBanner(
                        modeLabel: "夜间",
                        bgHex: session.draft.readerPaper.darkBackgroundHex ?? "#181512",
                        textHex: session.draft.readerPaper.darkTextHex ?? "#CEC5B8"
                    ) { fixedHex in
                        session.draft.readerPaper.darkTextHex = fixedHex
                        feedbackNotice = "已优化夜间护眼正文墨色（对比度 ≥ 7:1）"
                    }
                }
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // 3. Reader Paper Wallpaper (Asset Library + Photos)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("阅读正文壁纸（日 / 夜独立）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    if session.draft.readerPaper.backgroundImageFilename != nil || session.draft.readerPaper.darkBackgroundImageFilename != nil {
                        Button("清除") {
                            session.clearPhoto(.readerLight)
                            session.clearPhoto(.readerDark)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.destructiveInk)
                        .buttonStyle(.plain)
                    }
                }

                // One-Tap Library Picker for Reader Wallpaper
                HStack(spacing: 8) {
                    Button {
                        assetPickerRequest = AssetPickerRequest(
                            kind: .wallpaper,
                            title: "选择阅读日间壁纸",
                            selectedFilename: session.draft.readerPaper.backgroundImageFilename
                        ) { asset in
                            session.draft.readerPaper.backgroundImageFilename = asset.filename
                            feedbackNotice = "已套用素材库壁纸「\(asset.name)」"
                        }
                    } label: {
                        Label("素材库 · 日间", systemImage: "square.stack.3d.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.primaryButtonFg)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(editorChromePalette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        assetPickerRequest = AssetPickerRequest(
                            kind: .wallpaper,
                            title: "选择阅读夜间壁纸",
                            selectedFilename: session.draft.readerPaper.darkBackgroundImageFilename
                        ) { asset in
                            session.draft.readerPaper.darkBackgroundImageFilename = asset.filename
                            feedbackNotice = "已套用素材库壁纸「\(asset.name)」"
                        }
                    } label: {
                        Label("素材库 · 夜间", systemImage: "moon.stars.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.accent)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(editorChromePalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    PhotosPicker(selection: $readerPhotoItem, matching: .images) {
                        Label(lightPhotoTitle, systemImage: "sun.max")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(pickerPalette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(pickerPalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    PhotosPicker(selection: $readerDarkPhotoItem, matching: .images) {
                        Label(darkPhotoTitle, systemImage: "moon")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(pickerPalette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(pickerPalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                let activeReaderFilename = session.draft.readerPaper.resolvedBackgroundImageFilename(isDark: previewIsDark)
                if let filename = activeReaderFilename,
                   let img = themeManager.assetStore.image(named: filename) {
                    HStack(spacing: 8) {
                        Button {
                            applyExtractedColors(from: img, sourceLabel: "阅读壁纸")
                        } label: {
                            Label("智能取色", systemImage: "wand.and.stars")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(editorChromePalette.primaryButtonFg)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(editorChromePalette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            _ = try? themeManager.assetStore.registerExistingFile(
                                filename: filename,
                                kind: .wallpaper,
                                name: "\(session.draft.name.isEmpty ? "主题" : session.draft.name) · 阅读壁纸"
                            )
                            themeManager.bumpAssetLibraryRevision()
                            feedbackNotice = "已将该壁纸收录进主题素材库"
                        } label: {
                            Label("收录进库", systemImage: "tray.and.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(editorChromePalette.accent)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(editorChromePalette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    labeledSlider("护眼蒙层浓度", valueText: "\(themeSafeInt(session.draft.readerPaper.backgroundOverlayOpacity * 100))%") {
                        Slider(value: $session.draft.readerPaper.backgroundOverlayOpacity, in: 0.15...0.92, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }

                    labeledSlider("壁纸柔焦模糊", valueText: "\(themeSafeInt(session.draft.readerPaper.backgroundBlur)) pt") {
                        Slider(value: $session.draft.readerPaper.backgroundBlur, in: 0...20, step: 1)
                            .tint(editorChromePalette.accent)
                    }

                    Toggle("无缝纹理平铺模式", isOn: $session.draft.readerPaper.backgroundTileMode)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                        .tint(editorChromePalette.accent)
                }
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // 4. Global App Chrome Wallpaper (Asset Library + Photos)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("全局界面背景壁纸（浅 / 深独立）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    if session.draft.chrome.backgroundImageFilename != nil || session.draft.chrome.darkBackgroundImageFilename != nil {
                        Button("清除") {
                            session.clearPhoto(.global)
                            session.clearPhoto(.globalDark)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.destructiveInk)
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        assetPickerRequest = AssetPickerRequest(
                            kind: .wallpaper,
                            title: "选择全局浅色壁纸",
                            selectedFilename: session.draft.chrome.backgroundImageFilename
                        ) { asset in
                            session.draft.chrome.backgroundImageFilename = asset.filename
                            canvasMode = .bookshelf
                            feedbackNotice = "已套用全局浅色壁纸「\(asset.name)」"
                        }
                    } label: {
                        Label("素材库 · 浅色", systemImage: "square.stack.3d.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.primaryButtonFg)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(editorChromePalette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        assetPickerRequest = AssetPickerRequest(
                            kind: .wallpaper,
                            title: "选择全局深色壁纸",
                            selectedFilename: session.draft.chrome.darkBackgroundImageFilename
                        ) { asset in
                            session.draft.chrome.darkBackgroundImageFilename = asset.filename
                            canvasMode = .bookshelf
                            feedbackNotice = "已套用全局深色壁纸「\(asset.name)」"
                        }
                    } label: {
                        Label("素材库 · 深色", systemImage: "moon.stars.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.accent)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(editorChromePalette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    PhotosPicker(selection: $globalPhotoItem, matching: .images) {
                        Label(
                            session.draft.chrome.backgroundImageFilename == nil ? "浅色相册" : "换浅色图",
                            systemImage: "sun.max"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(pickerPalette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(pickerPalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    PhotosPicker(selection: $globalDarkPhotoItem, matching: .images) {
                        Label(
                            session.draft.chrome.darkBackgroundImageFilename == nil ? "深色相册" : "换深色图",
                            systemImage: "moon"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(pickerPalette.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(pickerPalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                if let filename = session.draft.chrome.resolvedBackgroundImageFilename(isDark: previewIsDark),
                   let img = themeManager.assetStore.image(named: filename) {
                    HStack(spacing: 8) {
                        Button {
                            applyExtractedColors(from: img, sourceLabel: "全局壁纸")
                        } label: {
                            Label("智能取色", systemImage: "wand.and.stars")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(editorChromePalette.primaryButtonFg)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(editorChromePalette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            _ = try? themeManager.assetStore.registerExistingFile(
                                filename: filename,
                                kind: .wallpaper,
                                name: "\(session.draft.name.isEmpty ? "主题" : session.draft.name) · 全局壁纸"
                            )
                            themeManager.bumpAssetLibraryRevision()
                            feedbackNotice = "已将该全局壁纸收录进主题素材库"
                        } label: {
                            Label("收录进库", systemImage: "tray.and.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(editorChromePalette.accent)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(editorChromePalette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    labeledSlider("背景模糊", valueText: "\(themeSafeInt(session.draft.chrome.backgroundBlur)) pt") {
                        Slider(value: $session.draft.chrome.backgroundBlur, in: 0...24, step: 1)
                            .tint(editorChromePalette.accent)
                    }
                    labeledSlider("蒙层压暗", valueText: "\(themeSafeInt(session.draft.chrome.backgroundOverlayOpacity * 100))%") {
                        Slider(value: $session.draft.chrome.backgroundOverlayOpacity, in: 0.15...0.90, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }
                }
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // 5. Bookshelf Default Cover Pool (Multi-image deterministic hash)
            defaultCoverPoolCard

            // 6. Optional Theme-Bound Ambient Soundscape (bundled in `.qtheme`)
            ThemeAmbientBindingCard(packID: session.draft.id, palette: editorChromePalette)
        }
    }

    private var defaultCoverPoolCard: some View {
        let lightPool = session.draft.chrome.defaultCoverLightFilenames
        let darkPool = session.draft.chrome.defaultCoverDarkFilenames
        let p = editorChromePalette

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("书架默认封面池（多图固定分配）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.inkPrimary)
                    Text("按书目稳定哈希分配封面，支持浅/深色独立池")
                        .font(.caption2)
                        .foregroundStyle(p.inkMuted)
                }
                Spacer()
                if !lightPool.isEmpty || !darkPool.isEmpty {
                    Button("清空") {
                        session.draft.chrome.defaultCoverLightFilenames.removeAll()
                        session.draft.chrome.defaultCoverDarkFilenames.removeAll()
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(p.destructiveInk)
                    .buttonStyle(.plain)
                }
            }

            Toggle("强制替换所有书籍原有封面", isOn: $session.draft.chrome.forceDefaultCover)
                .font(.caption.weight(.medium))
                .foregroundStyle(p.inkPrimary)
                .tint(p.accent)

            HStack(spacing: 8) {
                PhotosPicker(selection: $defaultCoverLightPhotoItem, matching: .images) {
                    Label("添加浅色封面 (\(lightPool.count))", systemImage: "sun.max")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(p.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(p.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                PhotosPicker(selection: $defaultCoverDarkPhotoItem, matching: .images) {
                    Label("添加深色封面 (\(darkPool.count))", systemImage: "moon")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(p.inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(p.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            if !lightPool.isEmpty {
                defaultCoverThumbnailStrip(title: "浅色封面池", filenames: lightPool, isDark: false)
            }
            if !darkPool.isEmpty {
                defaultCoverThumbnailStrip(title: "深色封面池", filenames: darkPool, isDark: true)
            }
        }
        .padding(12)
        .background(p.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func defaultCoverThumbnailStrip(title: String, filenames: [String], isDark: Bool) -> some View {
        let p = editorChromePalette
        return VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(p.inkMuted)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(filenames.enumerated()), id: \.offset) { idx, name in
                        ZStack(alignment: .topTrailing) {
                            if let img = themeManager.assetStore.image(named: name) {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 46, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            } else {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(p.cardElevated)
                                    .frame(width: 46, height: 64)
                            }

                            Button {
                                if isDark {
                                    if idx < session.draft.chrome.defaultCoverDarkFilenames.count {
                                        session.draft.chrome.defaultCoverDarkFilenames.remove(at: idx)
                                    }
                                } else {
                                    if idx < session.draft.chrome.defaultCoverLightFilenames.count {
                                        session.draft.chrome.defaultCoverLightFilenames.remove(at: idx)
                                    }
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(p.destructiveInk)
                                    .background(p.cardSurface, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .offset(x: 4, y: -4)
                        }
                        .padding(.top, 4)
                        .padding(.trailing, 4)
                    }
                }
            }
        }
    }

    // MARK: - Deck Card 6: Colors, Liquid Glass Material & Layout Density (All Flat, Zero Buried Subpages)

    var colorsAndGlassDeckControls: some View {
        let lightBase = AppSkinPalette.palette(for: session.draft.baseSkin, colorScheme: .light)
        let darkBase = AppSkinPalette.palette(for: session.draft.baseSkin, colorScheme: .dark)

        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                TextField("主题名称", text: $session.draft.name)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                TextField("主题简介（可选）", text: $session.draft.tagline)
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Picker("基底风格", selection: $session.draft.baseSkin) {
                    ForEach(AppSkinKind.allCases) { skin in
                        Text(skin.displayName).tag(skin)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Curated Dual-Mode Color Palettes
            VStack(alignment: .leading, spacing: 8) {
                Text("精选双态色板（一键配齐日/夜）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkMuted)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(CuratedThemePalette.presets) { preset in
                            let isMatched = (session.draft.chrome.accentHex == preset.lightAccentHex && session.draft.chrome.canvasTintHex == preset.lightCanvasHex)
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    preset.apply(to: &session.draft, includeReaderPaper: true)
                                    session.draft.readerPaper.linkPaperColors = true
                                }
                                feedbackNotice = "已套用「\(preset.name)」双态配色"
                            } label: {
                                VStack(spacing: 4) {
                                    HStack(spacing: 0) {
                                        Color(uiColor: UIColor(hexString: preset.lightAccentHex) ?? UIColor(editorChromePalette.accent))
                                        Color(uiColor: UIColor(hexString: preset.lightCanvasHex) ?? UIColor(editorChromePalette.canvasTop))
                                        Color(uiColor: UIColor(hexString: preset.darkCanvasHex) ?? UIColor(editorChromePalette.canvasTop))
                                    }
                                    .frame(width: 52, height: 20)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.6))

                                    Text(preset.name)
                                        .font(.system(size: 10, weight: isMatched ? .semibold : .regular))
                                        .foregroundStyle(isMatched ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(
                                    isMatched ? editorChromePalette.accent.opacity(0.10) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(isMatched ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Liquid Glass Material + Interface Colors
            VStack(alignment: .leading, spacing: 10) {
                Text("液态玻璃材质与配色")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkMuted)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(LiquidGlassMaterialStyle.allCases) { style in
                        let selected = (session.draft.chrome.glassStyle == style)
                        Button {
                            session.draft.chrome.glassStyle = style
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        let derived = ThemeColorExtractor.deriveNightPalette(
                            lightAccentHex: session.draft.chrome.accentHex,
                            lightCanvasHex: session.draft.chrome.canvasTintHex,
                            lightPaperHex: session.draft.readerPaper.lightBackgroundHex
                        )
                        withAnimation(.easeInOut(duration: 0.2)) {
                            session.draft.chrome.darkAccentHex = derived.darkAccentHex
                            session.draft.chrome.darkCanvasTintHex = derived.darkCanvasHex
                            session.draft.chrome.darkCardSurfaceHex = derived.darkCardHex
                            session.draft.chrome.darkInkPrimaryHex = derived.darkInkHex
                            session.draft.readerPaper.darkBackgroundHex = derived.darkPaperBgHex
                            session.draft.readerPaper.darkTextHex = derived.darkPaperTextHex
                            session.draft.readerPaper.linkPaperColors = true
                        }
                        feedbackNotice = "已由日间配色智能推导护眼夜间配色（AAA 对比度）"
                    } label: {
                        Label("由日间推夜间", systemImage: "moon.stars")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.accent)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(editorChromePalette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        let derived = ThemeColorExtractor.deriveDayPalette(
                            darkAccentHex: session.draft.chrome.darkAccentHex,
                            darkCanvasHex: session.draft.chrome.darkCanvasTintHex,
                            darkPaperHex: session.draft.readerPaper.darkBackgroundHex
                        )
                        withAnimation(.easeInOut(duration: 0.2)) {
                            session.draft.chrome.accentHex = derived.lightAccentHex
                            session.draft.chrome.canvasTintHex = derived.lightCanvasHex
                            session.draft.chrome.cardSurfaceHex = derived.lightCardHex
                            session.draft.chrome.inkPrimaryHex = derived.lightInkHex
                            session.draft.readerPaper.lightBackgroundHex = derived.lightPaperBgHex
                            session.draft.readerPaper.lightTextHex = derived.lightPaperTextHex
                            session.draft.readerPaper.linkPaperColors = true
                        }
                        feedbackNotice = "已由夜间配色智能推导日间配色（AAA 对比度）"
                    } label: {
                        Label("由夜间推日间", systemImage: "sun.max")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                // 6-Point WCAG Readability Audit & One-Tap Auto-Fix
                contrastHealthAuditCard

                Divider().opacity(0.3)

                optionalColorPickerRow(title: "浅色强调色", hex: $session.draft.chrome.accentHex, fallbackColor: lightBase.accent)
                optionalColorPickerRow(title: "浅色画布底色", hex: $session.draft.chrome.canvasTintHex, fallbackColor: lightBase.canvasTop)

                DisclosureGroup("浅色卡片、文字与边框色") {
                    VStack(spacing: 10) {
                        optionalColorPickerRow(title: "浅色卡片底色", hex: $session.draft.chrome.cardSurfaceHex, fallbackColor: lightBase.cardSurface)
                        optionalColorPickerRow(title: "浅色主文字色", hex: $session.draft.chrome.inkPrimaryHex, fallbackColor: lightBase.inkPrimary)
                        optionalColorPickerRow(title: "浅色卡片边框色", hex: $session.draft.chrome.cardBorderHex, fallbackColor: lightBase.cardBorder)
                    }
                    .padding(.top, 8)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(editorChromePalette.inkSecondary)
                .tint(editorChromePalette.accent)

                DisclosureGroup("深色模式独立配色（留空自动护眼）") {
                    VStack(spacing: 10) {
                        optionalColorPickerRow(title: "深色强调色", hex: $session.draft.chrome.darkAccentHex, fallbackColor: darkBase.accent)
                        optionalColorPickerRow(title: "深色画布底色", hex: $session.draft.chrome.darkCanvasTintHex, fallbackColor: darkBase.canvasTop)
                        optionalColorPickerRow(title: "深色卡片底色", hex: $session.draft.chrome.darkCardSurfaceHex, fallbackColor: darkBase.cardSurface)
                        optionalColorPickerRow(title: "深色主文字色", hex: $session.draft.chrome.darkInkPrimaryHex, fallbackColor: darkBase.inkPrimary)
                        optionalColorPickerRow(title: "深色卡片边框色", hex: $session.draft.chrome.darkCardBorderHex, fallbackColor: darkBase.cardBorder)
                    }
                    .padding(.top, 8)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(editorChromePalette.inkSecondary)
                .tint(editorChromePalette.accent)

                DisclosureGroup("玻璃染色、字体与布局细节") {
                    VStack(spacing: 10) {
                        optionalColorPickerRow(title: "浅色玻璃染色", hex: $session.draft.chrome.glassTintHex, fallbackColor: lightBase.accent)
                        optionalColorPickerRow(title: "深色玻璃染色", hex: $session.draft.chrome.darkGlassTintHex, fallbackColor: darkBase.accent)
                        labeledSlider("玻璃染色强度", valueText: "\(themeSafeInt(session.draft.chrome.glassTintOpacity * 100))%") {
                            Slider(value: $session.draft.chrome.glassTintOpacity, in: 0...0.45, step: 0.05)
                                .tint(editorChromePalette.accent)
                        }
                        HStack {
                            Text("标题字体")
                                .font(.caption)
                                .foregroundStyle(editorChromePalette.inkPrimary)
                            Spacer()
                            Picker("标题字体", selection: $session.draft.chrome.titleFontStyle) {
                                ForEach(ThemeTitleFontStyle.allCases) { f in Text(f.displayName).tag(f) }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 184)
                        }
                        HStack {
                            Text("列表密度")
                                .font(.caption)
                                .foregroundStyle(editorChromePalette.inkPrimary)
                            Spacer()
                            Picker("密度", selection: $session.draft.chrome.listDensity) {
                                ForEach(ThemeListDensity.allCases) { d in Text(d.displayName).tag(d) }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 160)
                        }
                        labeledSlider("卡片圆角", valueText: "\(themeSafeInt(session.draft.chrome.cardCornerRadius)) pt") {
                            Slider(value: $session.draft.chrome.cardCornerRadius, in: 8...26, step: 2)
                                .tint(editorChromePalette.accent)
                        }
                        labeledSlider("卡片不透明度", valueText: "\(themeSafeInt(session.draft.chrome.cardOpacity * 100))%") {
                            Slider(value: $session.draft.chrome.cardOpacity, in: 0.55...1.0, step: 0.05)
                                .tint(editorChromePalette.accent)
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(editorChromePalette.inkSecondary)
                .tint(editorChromePalette.accent)
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    var dialogueAndTTSCard: some View {
        let isGlassBubbles = (session.draft.readerPaper.dialogueHighlightStyle == .liquidGlassBubbles)
        return VStack(alignment: .leading, spacing: 12) {
            Text("正文对话与听书跟读高亮")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(editorChromePalette.inkPrimary)

            Text("对话高亮方式")
                .font(.caption.weight(.medium))
                .foregroundStyle(editorChromePalette.inkSecondary)

            HStack(spacing: 8) {
                ForEach(DialogueHighlightStyle.allCases) { style in
                    let selected = (session.draft.readerPaper.dialogueHighlightStyle == style)
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            session.draft.readerPaper.dialogueHighlightStyle = style
                        }
                    } label: {
                        Text(style.displayName)
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            if isGlassBubbles {
                Toggle("气泡内隐藏首尾引号", isOn: $session.draft.readerPaper.dialogueBubbleStripQuotes)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(editorChromePalette.inkPrimary)
                    .tint(editorChromePalette.accent)

                Text("独立对话段将自动按微信左右交替形式渲染为液态玻璃气泡，旁白段落保持全宽正文。")
                    .font(.caption2)
                    .foregroundStyle(editorChromePalette.inkMuted)
            }

            optionalColorPickerRow(
                title: isGlassBubbles ? "右侧气泡玻璃染色（留空默认微信绿）" : "对话引号独立染色",
                hex: $session.draft.readerPaper.dialogueColorHex,
                fallbackColor: isGlassBubbles ? Color(red: 0.32, green: 0.84, blue: 0.38) : editorChromePalette.accent
            )

            Divider().opacity(0.35)

            Text("听书朗读当前段高亮样式")
                .font(.caption.weight(.medium))
                .foregroundStyle(editorChromePalette.inkSecondary)

            HStack(spacing: 8) {
                ForEach(TTSHighlightStyle.allCases) { style in
                    let selected = (session.draft.readerPaper.ttsHighlightStyle == style)
                    Button {
                        session.draft.readerPaper.ttsHighlightStyle = style
                    } label: {
                        Text(style.displayName)
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                selected ? editorChromePalette.accent.opacity(0.12) : editorChromePalette.cardElevated,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            optionalColorPickerRow(
                title: "跟读高亮独立配色",
                hex: $session.draft.readerPaper.ttsHighlightHex,
                fallbackColor: editorChromePalette.accent
            )

            Divider().opacity(0.35)

            immersiveReadingEffectsSection
        }
        .padding(12)
        .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var immersiveReadingEffectsSection: some View {
        let allOn = session.draft.readerPaper.immersiveEffects.allEnabled
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("沉浸语境液态玻璃排版")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Text("自动识别独白、系统提示、诗词、转场与名场面热评")
                        .font(.caption2)
                        .foregroundStyle(editorChromePalette.inkMuted)
                }
                Spacer(minLength: 6)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        session.draft.readerPaper.immersiveEffects = allOn ? .default : .allOn
                    }
                } label: {
                    Text(allOn ? "全部关闭" : "一键全开")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(allOn ? editorChromePalette.inkSecondary : editorChromePalette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            allOn ? editorChromePalette.cardElevated : editorChromePalette.accent.opacity(0.12),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }

            Toggle("心理独白 / 传音柔雾轻气泡", isOn: $session.draft.readerPaper.immersiveEffects.thoughtBubblesEnabled)
                .font(.caption)
                .foregroundStyle(editorChromePalette.inkPrimary)
                .tint(editorChromePalette.accent)

            Toggle("系统提示 / 书信圣旨玻璃卡片", isOn: $session.draft.readerPaper.immersiveEffects.systemAndLetterCardsEnabled)
                .font(.caption)
                .foregroundStyle(editorChromePalette.inkPrimary)
                .tint(editorChromePalette.accent)

            Toggle("诗词 / 碑文居中雅笺卡", isOn: $session.draft.readerPaper.immersiveEffects.poetryCardsEnabled)
                .font(.caption)
                .foregroundStyle(editorChromePalette.inkPrimary)
                .tint(editorChromePalette.accent)

            Toggle("场景与时间转场分隔胶囊", isOn: $session.draft.readerPaper.immersiveEffects.sceneTransitionDividersEnabled)
                .font(.caption)
                .foregroundStyle(editorChromePalette.inkPrimary)
                .tint(editorChromePalette.accent)

            Toggle("名场面热评段落侧边流光条", isOn: $session.draft.readerPaper.immersiveEffects.hotParagraphGlowBarEnabled)
                .font(.caption)
                .foregroundStyle(editorChromePalette.inkPrimary)
                .tint(editorChromePalette.accent)
        }
    }

    // MARK: - Settings & Subpage Cards Theme Editor

    var settingsCardsDeckControls: some View {
        let p = previewPalette
        let cardCfg = session.draft.chrome.settingsCard
        let svgBinding = Binding<String>(
            get: { session.draft.chrome.settingsCard.decorationSVG ?? "" },
            set: { newVal in
                let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                session.draft.chrome.settingsCard.decorationSVG = trimmed.isEmpty ? nil : newVal
            }
        )
        let cssBinding = Binding<String>(
            get: { session.draft.chrome.settingsCard.customCSS ?? "" },
            set: { newVal in
                let trimmed = newVal.trimmingCharacters(in: .whitespacesAndNewlines)
                session.draft.chrome.settingsCard.customCSS = trimmed.isEmpty ? nil : newVal
            }
        )

        return VStack(alignment: .leading, spacing: 12) {
            // 1. Live Settings Card Preview
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("设置与二级栏目实时预览")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkSecondary)
                    Spacer()
                    Button("编辑全部图标") {
                        jumpToModule(.icons)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(editorChromePalette.accent)
                    .buttonStyle(.plain)
                }

                VStack(spacing: 0) {
                    previewSettingsCardRow(
                        slot: .settingsSources,
                        title: "开源书源 3.0",
                        badge: "8 启用",
                        accentBadge: true,
                        palette: p
                    )
                    Divider().opacity(0.26).padding(.leading, 44)
                    previewSettingsCardRow(
                        slot: .settingsOPDS,
                        title: "私有书库 OPDS",
                        badge: "HTTPS",
                        accentBadge: false,
                        palette: p
                    )
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 12)
                .groupedStudyCard(p)

                Text("轻点预览行左侧图标可直接替换为相册贴纸或素材库图标")
                    .font(.caption2)
                    .foregroundStyle(editorChromePalette.inkMuted)
            }

            // 2. Icon Badge Frame Style
            VStack(alignment: .leading, spacing: 8) {
                Text("默认图标底座样式（自定义贴纸自动纯净高清展示）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkSecondary)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(SettingsIconBadgeStyle.allCases) { style in
                        let selected = (cardCfg.iconBadgeStyle == style)
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                session.draft.chrome.settingsCard.iconBadgeStyle = style
                            }
                        } label: {
                            Text(style.displayName)
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .foregroundStyle(selected ? editorChromePalette.accent : editorChromePalette.inkPrimary)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(
                                    selected ? editorChromePalette.accent.opacity(0.14) : editorChromePalette.cardElevated,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected ? editorChromePalette.accent : .clear, lineWidth: 1.2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // 3. Colors, Tint, Opacity & Border
            VStack(alignment: .leading, spacing: 10) {
                Text("文字、底色与边框")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(editorChromePalette.inkPrimary)

                optionalColorPickerRow(
                    title: "栏目标题色",
                    hex: $session.draft.chrome.settingsCard.titleColorHex,
                    fallbackColor: p.inkPrimary
                )
                optionalColorPickerRow(
                    title: "栏目副标题 / 角标色",
                    hex: $session.draft.chrome.settingsCard.subtitleColorHex,
                    fallbackColor: p.inkSecondary
                )
                optionalColorPickerRow(
                    title: "卡片底色染色",
                    hex: $session.draft.chrome.settingsCard.cardTintHex,
                    fallbackColor: p.cardSurface
                )
                labeledSlider("卡片底色不透明度", valueText: "\(themeSafeInt(cardCfg.cardOpacity * 100))%") {
                    Slider(value: $session.draft.chrome.settingsCard.cardOpacity, in: 0.15...1.0, step: 0.05)
                        .tint(editorChromePalette.accent)
                }
                optionalColorPickerRow(
                    title: "卡片边框色",
                    hex: $session.draft.chrome.settingsCard.borderColorHex,
                    fallbackColor: p.cardBorder
                )
                labeledSlider("卡片边框粗细", valueText: String(format: "%.1f pt", cardCfg.borderWidth)) {
                    Slider(value: $session.draft.chrome.settingsCard.borderWidth, in: 0...3.0, step: 0.2)
                        .tint(editorChromePalette.accent)
                }
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // 4. Optional Card Background Texture / Image
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("卡片底纹 / 背景图")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    if cardCfg.backgroundImageFilename != nil {
                        Button("清除") {
                            session.clearPhoto(.settingsCard)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.destructiveInk)
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        assetPickerRequest = AssetPickerRequest(
                            kind: .texture,
                            title: "选择栏目卡片底纹",
                            selectedFilename: cardCfg.backgroundImageFilename
                        ) { asset in
                            session.draft.chrome.settingsCard.backgroundImageFilename = asset.filename
                            feedbackNotice = "已套用栏目卡片底纹「\(asset.name)」"
                        }
                    } label: {
                        Label("从素材库选图", systemImage: "square.stack.3d.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.primaryButtonFg)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(editorChromePalette.primaryButtonBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    PhotosPicker(selection: $settingsCardPhotoItem, matching: .images) {
                        Label(cardCfg.backgroundImageFilename == nil ? "相册选图" : "更换图片", systemImage: "photo")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(editorChromePalette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                if let bgFilename = cardCfg.backgroundImageFilename {
                    Button {
                        let themeTitle = session.draft.name.isEmpty ? "主题" : session.draft.name
                        _ = try? themeManager.assetStore.registerExistingFile(
                            filename: bgFilename,
                            kind: .texture,
                            name: "\(themeTitle) · 栏目底纹"
                        )
                        themeManager.bumpAssetLibraryRevision()
                        feedbackNotice = "已将该卡片底纹收录进主题素材库"
                    } label: {
                        Label("收录进主题素材库", systemImage: "tray.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.accent)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(editorChromePalette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    labeledSlider("底纹显示浓度", valueText: "\(themeSafeInt(cardCfg.backgroundImageOpacity * 100))%") {
                        Slider(value: $session.draft.chrome.settingsCard.backgroundImageOpacity, in: 0.05...0.75, step: 0.05)
                            .tint(editorChromePalette.accent)
                    }
                }

                Divider().opacity(0.28)

                Button {
                    showNineSliceEditor = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.grid.3x3")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(editorChromePalette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("九宫格拉伸背景（.9 切片）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(editorChromePalette.inkPrimary)
                            Text("四角保真不畸变，可自由拖拽调整切片边距")
                                .font(.caption2)
                                .foregroundStyle(editorChromePalette.inkMuted)
                        }
                        Spacer()
                        let nsActive = cardCfg.nineSlice?.isEnabled == true && cardCfg.nineSlice?.hasAnyImage == true
                        Text(nsActive ? "已启用" : "配置")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(nsActive ? editorChromePalette.accent : editorChromePalette.inkSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                nsActive ? editorChromePalette.accent.opacity(0.14) : editorChromePalette.cardElevated,
                                in: Capsule()
                            )
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(editorChromePalette.inkMuted)
                    }
                    .frame(minHeight: 40)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // 5. SVG Corner / Header Decoration
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("SVG 卡片角花 / 顶边装饰")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(editorChromePalette.inkPrimary)
                    Spacer()
                    if let rawSVG = cardCfg.decorationSVG, !rawSVG.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button("收录进库") {
                            let themeTitle = session.draft.name.isEmpty ? "主题" : session.draft.name
                            do {
                                _ = try themeManager.assetStore.saveLibrarySVG(
                                    name: "\(themeTitle) · 栏目角花",
                                    rawSVG: rawSVG
                                )
                                themeManager.bumpAssetLibraryRevision()
                                feedbackNotice = "已将该 SVG 角花收录进主题素材库"
                            } catch {
                                feedbackNotice = error.localizedDescription
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(editorChromePalette.accent)
                        .buttonStyle(.plain)

                        Button("清除") {
                            session.draft.chrome.settingsCard.decorationSVG = nil
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(editorChromePalette.destructiveInk)
                        .buttonStyle(.plain)
                    }
                }

                Picker("装饰位置", selection: $session.draft.chrome.settingsCard.decorationPosition) {
                    ForEach(SettingsCardDecorationPosition.allCases) { pos in
                        Text(pos.displayName).tag(pos)
                    }
                }
                .pickerStyle(.segmented)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            assetPickerRequest = AssetPickerRequest(
                                kind: .svg,
                                title: "选择卡片装饰 SVG",
                                selectedFilename: nil
                            ) { asset in
                                if let xml = asset.svgContent, !xml.isEmpty {
                                    session.draft.chrome.settingsCard.decorationSVG = xml
                                    feedbackNotice = "已套用 SVG 装饰「\(asset.name)」"
                                }
                            }
                        } label: {
                            Label("素材库 SVG", systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(editorChromePalette.accent)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 32)
                                .background(editorChromePalette.accent.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        ForEach(SettingsCardThemeConfig.starterCornerSVGs, id: \.name) { preset in
                            Button(preset.name) {
                                session.draft.chrome.settingsCard.decorationSVG = preset.xml
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(editorChromePalette.inkPrimary)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .background(editorChromePalette.cardElevated, in: Capsule())
                            .buttonStyle(.plain)
                        }
                    }
                }

                TextEditor(text: svgBinding)
                    .font(.system(size: 11, design: .monospaced))
                    .focused($isCodeEditorFocused)
                    .frame(minHeight: 68, maxHeight: 110)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .background(editorChromePalette.cardSurface.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.7)
                    )

                Text("支持 {{accent}} 主题色占位符，自动随浅/深色和主色联动")
                    .font(.caption2)
                    .foregroundStyle(editorChromePalette.inkMuted)
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // 6. Optional CSS Box Rules + Reset
            VStack(alignment: .leading, spacing: 10) {
                DisclosureGroup("高级 CSS 盒模型覆盖（可选）") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextEditor(text: cssBinding)
                            .font(.system(size: 11, design: .monospaced))
                            .focused($isCodeEditorFocused)
                            .frame(minHeight: 68, maxHeight: 110)
                            .padding(6)
                            .scrollContentBackground(.hidden)
                            .background(editorChromePalette.cardSurface.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(editorChromePalette.cardBorder, lineWidth: 0.7)
                            )

                        Text("示例：.card { border-radius: 22px; } .card-ornament { width: 18px; height: 18px; border-top: 2px solid var(--accent); border-right: 2px solid var(--accent); } .icon-badge { border-radius: 999px; border: 1.2px dashed var(--accent); }")
                            .font(.caption2)
                            .foregroundStyle(editorChromePalette.inkMuted)
                    }
                    .padding(.top, 8)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(editorChromePalette.inkSecondary)
                .tint(editorChromePalette.accent)

                if cardCfg != SettingsCardThemeConfig() {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            session.clearPhoto(.settingsCard)
                            session.draft.chrome.settingsCard = SettingsCardThemeConfig()
                        }
                        feedbackNotice = "已重置栏目卡片自定义样式"
                    } label: {
                        Text("重置全部栏目样式")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(editorChromePalette.destructiveInk)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(editorChromePalette.destructiveInk.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(editorChromePalette.cardElevated.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func previewSettingsCardRow(
        slot: ThemeIconSlot,
        title: String,
        badge: String,
        accentBadge: Bool,
        palette p: AppSkinPalette
    ) -> some View {
        HStack(spacing: 11) {
            Button {
                editingIconSlot = slot
            } label: {
                SettingsThemedIconBadge(slot: slot, palette: p, explicitPack: session.draft)
            }
            .buttonStyle(.plain)

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(p.settingsTitleColor)

            Spacer(minLength: 6)

            Text(badge)
                .font(.caption.weight(.medium))
                .foregroundStyle(accentBadge ? p.accent : p.settingsSubtitleColor)

            Image(systemName: "chevron.right")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(p.settingsSubtitleColor.opacity(0.75))
        }
        .padding(.vertical, 8)
    }

    var contrastHealthAuditCard: some View {
        let items = ThemeContrastAuditor.audit(pack: session.draft)
        let warningCount = items.filter { !$0.isHealthy }.count
        let p = editorChromePalette

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: warningCount == 0 ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(warningCount == 0 ? .green : .orange)
                Text(warningCount == 0 ? "WCAG 护眼对比度体检 · 全部通过" : "WCAG 对比度体检 · \(warningCount) 项偏低")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.inkPrimary)
                Spacer()
                if warningCount > 0 {
                    Button("一键修复") {
                        var fixedPack = session.draft
                        let fixed = ThemeContrastAuditor.autoFixLowContrast(in: &fixedPack)
                        withAnimation(.easeInOut(duration: 0.2)) {
                            session.draft = fixedPack
                        }
                        feedbackNotice = fixed > 0 ? "已自动修复 \(fixed) 项低对比度配色（可撤销）" : "当前配色对比度已达标"
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(p.primaryButtonFg)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(p.primaryButtonBg, in: Capsule())
                    .buttonStyle(.plain)
                }
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(items) { item in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(item.isHealthy ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text(item.title)
                            .font(.system(size: 10.5))
                            .foregroundStyle(p.inkSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text("\(String(format: "%.1f", item.ratio)) \(item.gradeLabel)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(item.isHealthy ? p.inkPrimary : .orange)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(p.cardSurface.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .padding(10)
        .background(p.cardElevated.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
