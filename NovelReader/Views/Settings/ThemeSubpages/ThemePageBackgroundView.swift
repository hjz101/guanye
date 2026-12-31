import PhotosUI
import SwiftUI

/// Dedicated Page Background subpage: global wallpaper, per-Tab wallpaper overrides,
/// blur/scrim controls, and Leaflow-inspired ambient color glow mixer.
struct ThemePageBackgroundView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    private enum TabScope: String, CaseIterable, Identifiable {
        case global = "global"
        case bookshelf = "bookshelf"
        case discover = "discover"
        case aiCompanion = "aiCompanion"
        case journal = "journal"
        case settings = "settings"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .global: return "全局"
            case .bookshelf: return "书架"
            case .discover: return "发现"
            case .aiCompanion: return "伴读"
            case .journal: return "手账"
            case .settings: return "设置"
            }
        }
    }

    @State private var scope: TabScope = .global
    @State private var lightPhotoItem: PhotosPickerItem?
    @State private var darkPhotoItem: PhotosPickerItem?
    @State private var landscapeLightPhotoItem: PhotosPickerItem?
    @State private var landscapeDarkPhotoItem: PhotosPickerItem?
    @State private var notice: String?
    // Local drag drafts drive the top preview card with 120Hz GPU blur without broadcasting
    // `ThemeManager` invalidations or full-res `CIGaussianBlur` jobs on every slider tick.
    @State private var dragGlow: Double?
    @State private var dragBlur: Double?
    @State private var dragOverlay: Double?

    private var effectiveGlow: Double {
        dragGlow ?? activePack.chrome.canvasGlowIntensity
    }

    private var effectiveBlur: Double {
        dragBlur ?? currentBlur
    }

    private var effectiveOverlay: Double {
        dragOverlay ?? currentOverlay
    }

    private var palette: AppSkinPalette {
        themeManager.resolvedPalette(colorScheme: colorScheme)
    }

    private var activePack: ThemePack {
        themeManager.effectivePack(for: colorScheme)
    }

    private var currentLightFilename: String? {
        scope == .global
            ? activePack.chrome.backgroundImageFilename
            : activePack.chrome.tabWallpaperOverrides[scope.rawValue]?.lightImageFilename
    }

    private var currentDarkFilename: String? {
        scope == .global
            ? activePack.chrome.darkBackgroundImageFilename
            : activePack.chrome.tabWallpaperOverrides[scope.rawValue]?.darkImageFilename
    }

    private var currentBlur: Double {
        scope == .global
            ? activePack.chrome.backgroundBlur
            : (activePack.chrome.tabWallpaperOverrides[scope.rawValue]?.blur ?? activePack.chrome.backgroundBlur)
    }

    private var currentOverlay: Double {
        scope == .global
            ? activePack.chrome.backgroundOverlayOpacity
            : (activePack.chrome.tabWallpaperOverrides[scope.rawValue]?.overlayOpacity ?? activePack.chrome.backgroundOverlayOpacity)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let notice {
                    Text(notice)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .groupedStudyCard(palette)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                AnyView(liveBackdropPreview)
                AnyView(scopeAndImageCard)
                AnyView(slidersCard)
            }
            .animation(AppMotion.snappy, value: notice)
            .animation(AppMotion.snappy, value: scope)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .groupedStudyCanvas(palette)
        .navigationTitle("页面壁纸与混色光晕")
        .navigationBarTitleDisplayMode(.inline)
        .hidesMainDock()
        .onChange(of: scope) { _, _ in
            commitDragDraftsIfNeeded()
        }
        .onDisappear {
            commitDragDraftsIfNeeded()
            ThemeSubpagePackMutator.flush(themeManager: themeManager)
        }
        .onChange(of: lightPhotoItem) { _, item in importPhoto(item, isDark: false, isLandscape: false) }
        .onChange(of: darkPhotoItem) { _, item in importPhoto(item, isDark: true, isLandscape: false) }
        .onChange(of: landscapeLightPhotoItem) { _, item in importPhoto(item, isDark: false, isLandscape: true) }
        .onChange(of: landscapeDarkPhotoItem) { _, item in importPhoto(item, isDark: true, isLandscape: true) }
    }

    private var liveBackdropPreview: some View {
        let resolvedFile = colorScheme == .dark
            ? (currentDarkFilename ?? currentLightFilename ?? activePack.chrome.resolvedBackgroundImageFilename(isDark: true))
            : (currentLightFilename ?? activePack.chrome.resolvedBackgroundImageFilename(isDark: false))

        return ZStack(alignment: .bottomLeading) {
            palette.canvasTop

            if effectiveGlow > 0.01 {
                RadialGradient(
                    colors: [
                        palette.accent.opacity(effectiveGlow * (colorScheme == .dark ? 0.34 : 0.28)),
                        Color.clear
                    ],
                    center: .topTrailing,
                    startRadius: 12,
                    endRadius: 240
                )
            }

            if let resolvedFile, !resolvedFile.isEmpty {
                ThemeBlurredBackdropView(
                    filename: resolvedFile,
                    blurRadius: effectiveBlur,
                    assetStore: themeManager.assetStore,
                    liveGPUBlur: true
                )
                palette.canvasTop.opacity(effectiveOverlay)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(scope == .global ? "全局默认背景" : "\(scope.label)页独立背景")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .liquidGlassSurface(palette, in: Capsule())
                Text("支持浅/深双模壁纸、按 Tab 独立覆盖与顶部混色光晕")
                    .font(.caption)
                    .foregroundStyle(palette.inkPrimary)
            }
            .padding(14)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 156)
        .clipShape(RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: palette.cardCornerRadius, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 0.8)
        )
    }

    private var scopeAndImageCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("生效范围")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            Picker("生效范围", selection: $scope) {
                ForEach(TabScope.allCases) { item in
                    Text(item.label).tag(item)
                }
            }
            .pickerStyle(.segmented)

            let lightLabel = currentLightFilename == nil ? "选浅色壁纸" : "换浅色壁纸"
            let darkLabel = currentDarkFilename == nil ? "选深色壁纸" : "换深色壁纸"
            let inkPrimary = palette.inkPrimary
            let cardElevated = palette.cardElevated

            HStack(spacing: 10) {
                PhotosPicker(selection: $lightPhotoItem, matching: .images) {
                    Label(lightLabel, systemImage: "sun.max")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                PhotosPicker(selection: $darkPhotoItem, matching: .images) {
                    Label(darkLabel, systemImage: "moon")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(inkPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }

            if scope == .global {
                let landLightLabel = activePack.chrome.landscapeBackgroundImageFilename == nil ? "横屏浅色图（iPad）" : "换横屏浅色图"
                let landDarkLabel = activePack.chrome.darkLandscapeBackgroundImageFilename == nil ? "横屏深色图（iPad）" : "换横屏深色图"

                HStack(spacing: 10) {
                    PhotosPicker(selection: $landscapeLightPhotoItem, matching: .images) {
                        Label(landLightLabel, systemImage: "ipad.landscape")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }

                    PhotosPicker(selection: $landscapeDarkPhotoItem, matching: .images) {
                        Label(landDarkLabel, systemImage: "ipad.landscape.badge.moon")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(inkPrimary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(cardElevated, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                }
            }

            if currentLightFilename != nil
                || currentDarkFilename != nil
                || (scope == .global && (activePack.chrome.landscapeBackgroundImageFilename != nil || activePack.chrome.darkLandscapeBackgroundImageFilename != nil)) {
                Button(scope == .global ? "清除全局壁纸" : "清除\(scope.label)独立覆盖（恢复跟随全局）") {
                    ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                        if scope == .global {
                            pack.chrome.backgroundImageFilename = nil
                            pack.chrome.darkBackgroundImageFilename = nil
                            pack.chrome.landscapeBackgroundImageFilename = nil
                            pack.chrome.darkLandscapeBackgroundImageFilename = nil
                        } else {
                            pack.chrome.tabWallpaperOverrides.removeValue(forKey: scope.rawValue)
                        }
                    }
                    notice = scope == .global ? "已清除全局壁纸" : "已恢复\(scope.label)页跟随全局壁纸"
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.destructiveInk)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .groupedStudyCard(palette)
    }

    private var slidersCard: some View {
        let glowBinding = Binding<Double>(
            get: { effectiveGlow },
            set: { dragGlow = $0 }
        )
        let blurBinding = Binding<Double>(
            get: { effectiveBlur },
            set: { dragBlur = $0 }
        )
        let overlayBinding = Binding<Double>(
            get: { effectiveOverlay },
            set: { dragOverlay = $0 }
        )

        return ThemeBackdropBlurAndOverlaySection(
            palette: palette,
            glowIntensity: glowBinding,
            blur: blurBinding,
            overlayOpacity: overlayBinding,
            onEditingChanged: { editing in
                if !editing { commitDragDraftsIfNeeded() }
            }
        )
        .padding(14)
        .groupedStudyCard(palette)
    }

    private func commitDragDraftsIfNeeded() {
        guard dragGlow != nil || dragBlur != nil || dragOverlay != nil else { return }
        let glow = dragGlow
        let blur = dragBlur
        let overlay = dragOverlay
        let activeScope = scope
        dragGlow = nil
        dragBlur = nil
        dragOverlay = nil
        ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
            if let glow { pack.chrome.canvasGlowIntensity = glow }
            if activeScope == .global {
                if let blur { pack.chrome.backgroundBlur = blur }
                if let overlay { pack.chrome.backgroundOverlayOpacity = overlay }
            } else {
                var ov = pack.chrome.tabWallpaperOverrides[activeScope.rawValue] ?? TabWallpaperOverride()
                if let blur { ov.blur = blur }
                if let overlay { ov.overlayOpacity = overlay }
                pack.chrome.tabWallpaperOverrides[activeScope.rawValue] = ov
            }
        }
    }

    private func importPhoto(_ item: PhotosPickerItem?, isDark: Bool, isLandscape: Bool) {
        guard let item else { return }
        Task { @MainActor in
            defer {
                if isLandscape {
                    if isDark { landscapeDarkPhotoItem = nil } else { landscapeLightPhotoItem = nil }
                } else {
                    if isDark { darkPhotoItem = nil } else { lightPhotoItem = nil }
                }
            }
            guard let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty,
                  let saved = try? themeManager.assetStore.saveImage(from: data) else { return }
            ThemeSubpagePackMutator.mutateEffectivePack(themeManager: themeManager, colorScheme: colorScheme) { pack in
                if scope == .global {
                    if isLandscape {
                        if isDark {
                            pack.chrome.darkLandscapeBackgroundImageFilename = saved
                        } else {
                            pack.chrome.landscapeBackgroundImageFilename = saved
                        }
                    } else if isDark {
                        pack.chrome.darkBackgroundImageFilename = saved
                    } else {
                        pack.chrome.backgroundImageFilename = saved
                    }
                } else {
                    var ov = pack.chrome.tabWallpaperOverrides[scope.rawValue] ?? TabWallpaperOverride()
                    if isDark {
                        ov.darkImageFilename = saved
                    } else {
                        ov.lightImageFilename = saved
                    }
                    pack.chrome.tabWallpaperOverrides[scope.rawValue] = ov
                }
            }
            let orientationTag = isLandscape ? "横屏" : ""
            notice = "已更新\(scope.label)\(orientationTag)\(isDark ? "深色" : "浅色")壁纸"
        }
    }
}
