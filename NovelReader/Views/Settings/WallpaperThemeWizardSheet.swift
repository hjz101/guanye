import PhotosUI
import SwiftUI
import UIKit

/// One-tap wizard that turns any user-picked photo into a complete Day + Night `ThemePack`
/// using `ThemeColorExtractor` and three curated mood presets.
struct WallpaperThemeWizardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let onCreate: (ThemePack) -> Void

    enum MoodPreset: String, CaseIterable, Identifiable {
        case clearGlass = "清透玻璃"
        case warmPaper = "温润纸感"
        case deepNight = "深邃暗夜"

        var id: String { rawValue }

        var subtitle: String {
            switch self {
            case .clearGlass: return "通透液态玻璃 · 轻柔虚化"
            case .warmPaper: return "宣纸肌理护眼 · 柔雾卡片"
            case .deepNight: return "低眩光深色画布 · 夜间沉浸"
            }
        }
    }

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var pickedImageData: Data?
    @State private var pickedUIImage: UIImage?
    @State private var extractedPalette: ExtractedWallpaperPalette?
    @State private var selectedMood: MoodPreset = .clearGlass
    @State private var themeName: String = ""
    @State private var applyToReaderPaper: Bool = true
    @State private var previewScheme: ColorScheme = .light
    @State private var errorMessage: String?

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var previewPack: ThemePack? {
        guard let extracted = extractedPalette else { return nil }
        return buildPack(extracted: extracted, wallpaperFilename: nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 1. Photo Picker Hero
                    let heroPalette = palette
                    let heroPickedImage = pickedUIImage
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        ZStack {
                            if let uiImage = heroPickedImage {
                                Image(uiImage: uiImage)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(height: 168)
                                    .clipped()
                                    .overlay(
                                        LinearGradient(
                                            colors: [.clear, .black.opacity(0.45)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .overlay(alignment: .bottomTrailing) {
                                        Label("更换图片", systemImage: "photo.badge.arrow.down")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(heroPalette.primaryButtonFg)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(heroPalette.primaryButtonBg.opacity(0.85), in: Capsule())
                                            .padding(10)
                                    }
                            } else {
                                VStack(spacing: 10) {
                                    Image(systemName: "wand.and.stars")
                                        .font(.system(size: 28, weight: .semibold))
                                        .foregroundStyle(heroPalette.accent)
                                    Text("选择一张相册图片")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(heroPalette.inkPrimary)
                                    Text("自动提取主色调，一键生成日/夜双模式完整主题")
                                        .font(.caption)
                                        .foregroundStyle(heroPalette.inkMuted)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 168)
                                .background(heroPalette.cardElevated)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(heroPalette.cardBorder, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(palette.destructiveInk)
                    }

                    if let extracted = extractedPalette {
                        // 2. Extracted Color Swatches
                        HStack(spacing: 8) {
                            colorDot("日间强调", hex: extracted.lightAccentHex)
                            colorDot("日间纸面", hex: extracted.paperLightBgHex)
                            colorDot("夜间强调", hex: extracted.darkAccentHex)
                            colorDot("夜间画布", hex: extracted.darkCanvasHex)
                        }
                        .padding(12)
                        .studyCard(palette, cornerRadius: 14)

                        // 3. Mood Preset Picker
                        VStack(alignment: .leading, spacing: 8) {
                            Text("选择氛围风格")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.inkSecondary)

                            HStack(spacing: 8) {
                                ForEach(MoodPreset.allCases) { mood in
                                    let selected = (selectedMood == mood)
                                    Button {
                                        withAnimation(AppMotion.snappy) {
                                            selectedMood = mood
                                            if mood == .deepNight { previewScheme = .dark }
                                        }
                                    } label: {
                                        VStack(spacing: 4) {
                                            Text(mood.rawValue)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                                            Text(mood.subtitle)
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(selected ? palette.primaryButtonFg.opacity(0.88) : palette.inkMuted)
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.8)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .padding(.horizontal, 6)
                                        .background(
                                            selected ? palette.accent : palette.cardElevated,
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        // 4. Name & Reader Paper Option
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("主题名称（如：林间晨雾）", text: $themeName)
                                .font(.subheadline)
                                .padding(10)
                                .background(palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                            Toggle("同时将图片设为阅读页背景（自动柔和虚化）", isOn: $applyToReaderPaper)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.inkPrimary)
                                .tint(palette.accent)
                        }
                        .padding(12)
                        .studyCard(palette, cornerRadius: 14)

                        // 5. Live Day / Night Specimen Preview
                        if let preview = previewPack {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("实时效果预览")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.inkSecondary)
                                    Spacer()
                                    Picker("模式", selection: $previewScheme) {
                                        Text("日间").tag(ColorScheme.light)
                                        Text("夜间").tag(ColorScheme.dark)
                                    }
                                    .pickerStyle(.segmented)
                                    .frame(width: 128)
                                }

                                ThemePaperSpecimenView(
                                    pack: preview,
                                    colorScheme: previewScheme,
                                    assetStore: themeManager.assetStore,
                                    compact: false
                                )
                                .frame(height: 196)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(palette.cardBorder, lineWidth: 0.8)
                                )
                            }
                        }
                    }
                }
                .padding(16)
            }
            .groupedStudyCanvas(palette)
            .navigationTitle("以图生主题向导")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(palette.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("生成并启用") {
                        commitGeneratedTheme()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .disabled(extractedPalette == nil || pickedImageData == nil)
                }
            }
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item else { return }
                Task { await loadPickedPhoto(item) }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func colorDot(_ title: String, hex: String) -> some View {
        let color = UIColor(hexString: hex).map(Color.init(uiColor:)) ?? palette.accent
        return VStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 24, height: 24)
                .overlay(Circle().strokeBorder(palette.cardBorder, lineWidth: 0.7))
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.inkSecondary)
            Text(hex)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(palette.inkMuted)
        }
        .frame(maxWidth: .infinity)
    }

    private func loadPickedPhoto(_ item: PhotosPickerItem) async {
        errorMessage = nil
        guard let data = try? await item.loadTransferable(type: Data.self),
              let uiImage = UIImage(data: data) else {
            errorMessage = "无法读取所选图片，请重新选择"
            return
        }
        pickedImageData = data
        pickedUIImage = uiImage
        if let extracted = ThemeColorExtractor.extractPalette(from: uiImage) {
            extractedPalette = extracted
            if themeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                themeName = "拾色主题 \(themeManager.customPacks.count + 1)"
            }
        } else {
            errorMessage = "无法提取该图片的主色调"
        }
    }

    private func buildPack(extracted: ExtractedWallpaperPalette, wallpaperFilename: String?) -> ThemePack {
        let cleanName = themeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "拾色主题" : cleanName

        var chrome = ChromeThemeConfig.default
        chrome.accentHex = extracted.lightAccentHex
        chrome.canvasTintHex = extracted.lightCanvasHex
        chrome.darkAccentHex = extracted.darkAccentHex
        chrome.darkCanvasTintHex = extracted.darkCanvasHex
        chrome.backgroundImageFilename = wallpaperFilename

        var paper = ReaderPaperThemeConfig.default
        paper.linkPaperColors = true
        paper.lightBackgroundHex = extracted.paperLightBgHex
        paper.lightTextHex = extracted.paperLightTextHex
        paper.darkBackgroundHex = extracted.paperDarkBgHex
        paper.darkTextHex = extracted.paperDarkTextHex
        if applyToReaderPaper {
            paper.backgroundImageFilename = wallpaperFilename
        }

        let baseSkin: AppSkinKind
        switch selectedMood {
        case .clearGlass:
            baseSkin = .pureGlass
            chrome.glassStyle = .clear
            chrome.backgroundBlur = 4
            chrome.backgroundOverlayOpacity = 0.48
            paper.texture = .none
            paper.backgroundBlur = 10
            paper.backgroundOverlayOpacity = 0.78
        case .warmPaper:
            baseSkin = .mistCeladon
            chrome.glassStyle = .frosted
            chrome.backgroundBlur = 10
            chrome.backgroundOverlayOpacity = 0.70
            paper.texture = .xuanPaper
            paper.textureIntensity = 0.42
            paper.backgroundBlur = 14
            paper.backgroundOverlayOpacity = 0.84
        case .deepNight:
            baseSkin = .midnightPrism
            chrome.glassStyle = .regular
            chrome.backgroundBlur = 6
            chrome.backgroundOverlayOpacity = 0.56
            paper.texture = .none
            paper.backgroundBlur = 12
            paper.backgroundOverlayOpacity = 0.74
        }

        return ThemePack(
            id: UUID().uuidString,
            version: ThemePack.schemaVersion,
            name: finalName,
            tagline: "由相册壁纸智能提取 · \(selectedMood.rawValue)",
            isBuiltIn: false,
            baseSkin: baseSkin,
            chrome: chrome,
            readerPaper: paper
        )
    }

    private func commitGeneratedTheme() {
        guard let data = pickedImageData, let extracted = extractedPalette else { return }
        do {
            let filename = try themeManager.assetStore.saveImage(from: data)
            let pack = buildPack(extracted: extracted, wallpaperFilename: filename)
            guard themeManager.updatePack(pack, pruneOrphans: false) else {
                errorMessage = themeManager.storageError ?? "主题保存失败"
                return
            }
            onCreate(pack)
            dismiss()
        } catch {
            errorMessage = "壁纸保存失败：\(error.localizedDescription)"
        }
    }
}
