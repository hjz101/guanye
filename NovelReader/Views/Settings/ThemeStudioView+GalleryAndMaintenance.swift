import SwiftUI
import UIKit

extension ThemeStudioView {

    // MARK: - Scope Selector (Global vs Independent Reader Theme)

    var scopeSelectorBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("生效范围", selection: $selectedScope) {
                ForEach(ThemeTargetScope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .pickerStyle(.segmented)

            if selectedScope == .reader {
                HStack(spacing: 8) {
                    if let dedicated = themeManager.readerPack {
                        Image(systemName: "book.pages.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                        Text("阅读页已独立使用「\(dedicated.name)」")
                            .font(.caption)
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button("跟随全局") {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                themeManager.selectReaderPack(nil)
                            }
                            statusBanner = "阅读主题已恢复跟随全局主题"
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                    } else {
                        Image(systemName: "link")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.inkMuted)
                        Text("阅读页当前跟随全局主题，点按下方任意卡片可独立指定")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .studyCard(palette, cornerRadius: 12)
            }
        }
    }

    // MARK: - Focused Active Theme Hero Stage

    var activeThemeHeroCard: some View {
        let pack = focusedPack
        let stagePalette = AppSkinPalette.palette(for: pack, colorScheme: colorScheme)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ThemePaperSpecimenView(
                    pack: pack,
                    colorScheme: colorScheme,
                    assetStore: themeManager.assetStore,
                    compact: false
                )
                .frame(width: 92, height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(stagePalette.cardBorder, lineWidth: 0.7)
                )

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(selectedScope == .global ? "当前全局" : (themeManager.readerPack == nil ? "阅读（跟随全局）" : "阅读专属"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(stagePalette.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(stagePalette.accent.opacity(0.12), in: Capsule())

                        Text(pack.chrome.glassStyle.displayName)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(stagePalette.inkSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .liquidGlassSurface(stagePalette, in: Capsule(), interactive: false)
                    }

                    Text(pack.name)
                        .font(.appTitle(size: 20, weight: .bold, palette: stagePalette))
                        .foregroundStyle(stagePalette.inkPrimary)
                        .lineLimit(1)

                    Text(pack.tagline)
                        .font(.caption)
                        .foregroundStyle(stagePalette.inkSecondary)
                        .lineLimit(2)

                    Spacer(minLength: 2)

                    // Live swatch dots
                    HStack(spacing: 6) {
                        Circle().fill(stagePalette.accent).frame(width: 12, height: 12)
                        Circle().fill(stagePalette.canvasTop).frame(width: 12, height: 12)
                            .overlay(Circle().strokeBorder(stagePalette.cardBorder, lineWidth: 0.6))
                        if let pair = pack.readerPaper.resolvedPaperHexPair(isDark: colorScheme == .dark),
                           let ui = UIColor(hexString: pair.backgroundHex) {
                            Circle().fill(Color(uiColor: ui)).frame(width: 12, height: 12)
                                .overlay(Circle().strokeBorder(stagePalette.cardBorder, lineWidth: 0.6))
                        }
                        if !pack.iconOverrides.isEmpty {
                            Text("\(pack.iconOverrides.count) 个自定义图标")
                                .font(.caption2)
                                .foregroundStyle(stagePalette.inkMuted)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    if pack.isBuiltIn {
                        cloneAndEdit(pack)
                    } else {
                        openEditor(pack)
                    }
                } label: {
                    Label(pack.isBuiltIn ? "复制并定制" : "编辑主题", systemImage: pack.isBuiltIn ? "doc.on.doc" : "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(LiquidGlassProminentButtonStyle(palette: stagePalette))

                Button {
                    previewingPack = pack
                } label: {
                    Label("全屏预览", systemImage: "eye")
                }
                .buttonStyle(LiquidGlassCapsuleButtonStyle(palette: stagePalette))
            }
        }
        .padding(16)
        .studyCard(palette, cornerRadius: 22)
    }

    // MARK: - Compact Appearance Mode Bar

    var compactAppearanceBar: some View {
        @Bindable var manager = themeManager
        return HStack(spacing: 12) {
            Text("外观模式")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.inkPrimary)

            Spacer()

            Picker("外观模式", selection: $manager.appearanceMode) {
                ForEach(AppAppearanceMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 210)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .studyCard(palette, cornerRadius: 16)
    }

    // MARK: - Section Header & Status Banner

    func sectionHeader(title: String, count: Int?, trailingHint: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.inkPrimary)
            if let count {
                Text("\(count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer()
            if let trailingHint {
                Text(trailingHint)
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .padding(.horizontal, 2)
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

    var maintenanceSummarySubtitle: String {
        var parts: [String] = []
        if themeManager.autoSwitchDayNightPacks {
            parts.append(themeManager.useScheduledDayNight ? "定时日夜已开" : "跟随系统日夜")
        } else {
            parts.append("日夜调度关闭")
        }
        parts.append("素材 \(ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file))")
        return parts.joined(separator: " · ")
    }

    // MARK: - 2-Column Gallery Card

    func galleryCard(for pack: ThemePack) -> some View {
        let isGlobalActive = (activeGlobalPack.id == pack.id)
        let isReaderDedicated = (themeManager.readerPack?.id == pack.id)
        let isSelectedForCurrentScope = (selectedScope == .global) ? isGlobalActive : (activeReaderPack.id == pack.id)
        let cardPalette = AppSkinPalette.palette(for: pack, colorScheme: colorScheme)

        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                ThemePaperSpecimenView(
                    pack: pack,
                    colorScheme: colorScheme,
                    assetStore: themeManager.assetStore,
                    compact: true
                )
                .frame(height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            isSelectedForCurrentScope ? cardPalette.accent : cardPalette.cardBorder,
                            lineWidth: isSelectedForCurrentScope ? 2 : 0.6
                        )
                )

                // Scope badges
                HStack(spacing: 4) {
                    if isGlobalActive {
                        badgePill("全局", accent: cardPalette.accent, fg: cardPalette.primaryButtonFg)
                    }
                    if isReaderDedicated {
                        badgePill("阅读", accent: cardPalette.inkPrimary, fg: cardPalette.canvasTop)
                    }
                }
                .padding(7)
            }

            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.inkPrimary)
                        .lineLimit(1)
                    Text(pack.chrome.glassStyle.displayName)
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                Menu {
                    packContextActions(for: pack)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Circle())
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(8)
        .studyCard(palette, cornerRadius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture {
            activatePack(pack, for: selectedScope)
        }
        .contextMenu {
            packContextActions(for: pack)
        }
    }

    private func badgePill(_ text: String, accent: Color, fg: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(fg)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(accent, in: Capsule())
    }

    @ViewBuilder
    private func packContextActions(for pack: ThemePack) -> some View {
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
                    if let preset = pack.typographyPreset {
                        settings.applyTypographyPreset(preset)
                    }
                }
                statusBanner = "已启用全局主题「\(pack.name)」"

            case .reader:
                themeManager.selectReaderPack(pack.id)
                if pack.readerPaper.linkPaperColors {
                    settings.followThemePaperColors = true
                }
                if let preset = pack.typographyPreset {
                    settings.applyTypographyPreset(preset)
                }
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
        do {
            exportItem = ShareableURL(url: try themeManager.exportPackArchive(pack))
        } catch {
            statusBanner = "导出失败：\(error.localizedDescription)"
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
            statusBanner = "剪贴板为空，请先复制主题口令或 JSON"
            return
        }
        do {
            let imported = try themeManager.importShareCode(text)
            settings.appSkin = imported.baseSkin
            statusBanner = "已导入主题「\(imported.name)」"
        } catch {
            statusBanner = "导入失败：\(error.localizedDescription)"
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
                let imported: ThemePack
                if url.pathExtension.lowercased() == "json" {
                    let data = try Data(contentsOf: url)
                    imported = try themeManager.importPackJSON(data, activateGlobal: selectedScope != .reader)
                } else {
                    imported = try themeManager.importPackArchive(from: url, activateGlobal: selectedScope != .reader)
                }
                if selectedScope == .reader {
                    themeManager.selectReaderPack(imported.id)
                } else {
                    settings.appSkin = imported.baseSkin
                }
                storageBytes = themeManager.assetStorageBytes()
                statusBanner = "已导入主题「\(imported.name)」"
            } catch {
                statusBanner = "主题包导入失败：\(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Level-2 Hub: Day/Night Automation, App Icons & Asset Maintenance

struct ThemePreferencesMaintenanceView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager
    @Binding var storageBytes: Int64

    @State private var currentAlternateIconName: String? = UIApplication.shared.alternateIconName
    @State private var feedbackMessage: String?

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

                // 3. Asset Storage & Garbage Collection
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("本地主题素材存储")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        Text("壁纸与自定义图标共占用 \(ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    Button("清理冗余") {
                        let removed = themeManager.pruneUnreferencedAssets()
                        storageBytes = themeManager.assetStorageBytes()
                        feedbackMessage = removed > 0
                            ? "已清理 \(removed) 个未被引用的冗余图片"
                            : "当前无冗余主题素材文件"
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(palette.accent.opacity(0.11), in: Capsule())
                    .buttonStyle(.plain)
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
