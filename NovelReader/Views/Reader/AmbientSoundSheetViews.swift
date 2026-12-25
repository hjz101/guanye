import SwiftUI
import UniformTypeIdentifiers

/// Dedicated Liquid Glass subpage / sheet for controlling reading ambient soundscapes,
/// independent mix volume, built-in offline tracks, and custom audio imports.
struct AmbientSoundSubpageView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    let palette: AppSkinPalette
    var activeThemePackID: String? = nil
    var showNavigationChrome: Bool = false
    var onDismiss: (() -> Void)? = nil

    @State private var soundPlayer = AmbientSoundPlayer.shared
    @State private var importMessage: String? = nil

    private var store: AmbientSoundStore { soundPlayer.store }

    private var resolvedSound: AmbientSoundItem {
        store.resolvedSound(forThemePackID: activeThemePackID)
    }

    private var isThemeBound: Bool {
        store.isUsingThemeBoundSound(forThemePackID: activeThemePackID)
    }

    private var audioFileTypes: [UTType] {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav]
        if let caf = UTType(filenameExtension: "caf") { types.append(caf) }
        return types
    }

    var body: some View {
        Group {
            if showNavigationChrome {
                NavigationStack {
                    scrollContent
                        .studyCanvas(palette)
                        .navigationTitle("伴读白噪音")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") { onDismiss?() }
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            } else {
                scrollContent
            }
        }
        .onAppear {
            soundPlayer.setControlPanelOpen(true, themePackID: activeThemePackID)
        }
        .onDisappear {
            soundPlayer.setControlPanelOpen(false)
        }
    }

    private var scrollContent: some View {
        ScrollView {
            VStack(spacing: 12) {
                masterControlCard
                dualTrackMixerCard
                builtInSoundscapesCard
                customAudioCard
            }
            .padding(.horizontal, 18)
            .padding(.top, showNavigationChrome ? 12 : 4)
            .padding(.bottom, 18)
        }
    }

    private var dualTrackMixerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("双轨混音叠加", systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                if let secID = store.secondarySoundID, let sec = store.item(forID: secID) {
                    Text("已叠加：\(sec.name)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.accent)
                } else {
                    Text("未叠加")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    let noneSelected = (store.secondarySoundID == nil)
                    Button {
                        soundPlayer.setSecondarySound(nil)
                    } label: {
                        Text("关闭")
                            .font(.caption2.weight(noneSelected ? .semibold : .regular))
                            .foregroundStyle(noneSelected ? palette.primaryButtonFg : palette.inkPrimary)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 32)
                            .background(noneSelected ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    ForEach(AmbientSoundItem.builtInItems.filter { $0.id != resolvedSound.id }) { item in
                        let selected = (store.secondarySoundID == item.id)
                        Button {
                            soundPlayer.setSecondarySound(item)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: item.kind.systemImage)
                                    .font(.caption2)
                                Text(item.name)
                                    .font(.caption2.weight(selected ? .semibold : .regular))
                            }
                            .foregroundStyle(selected ? palette.primaryButtonFg : palette.inkPrimary)
                            .padding(.horizontal, 11)
                            .frame(minHeight: 32)
                            .background(selected ? palette.primaryButtonBg : palette.cardElevated, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if store.secondarySoundID != nil {
                HStack(spacing: 8) {
                    Text("副轨音量")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                    Slider(
                        value: Binding(
                            get: { store.secondaryVolume },
                            set: { soundPlayer.setSecondaryVolume($0) }
                        ),
                        in: 0.05...1.0
                    )
                    .tint(palette.accent)
                    Text("\(Int((store.secondaryVolume * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }

            Toggle(isOn: Binding(
                get: { store.duckDuringTTS },
                set: { soundPlayer.setDuckDuringTTS($0) }
            )) {
                Text("听书 / 朗读时自动压低环境音")
                    .font(.caption)
                    .foregroundStyle(palette.inkSecondary)
            }
            .tint(palette.accent)

            Toggle(isOn: Binding(
                get: { ReadingEnhancementStore.shared.sceneAmbienceAutoEnabled },
                set: { ReadingEnhancementStore.shared.sceneAmbienceAutoEnabled = $0 }
            )) {
                HStack(spacing: 6) {
                    Text("按章节场景自动匹配白噪音")
                        .font(.caption)
                        .foregroundStyle(palette.inkSecondary)
                    let mood = ReadingEnhancementStore.shared.detectedSceneMood
                    if ReadingEnhancementStore.shared.sceneAmbienceAutoEnabled, mood != .neutral {
                        Text(mood.displayName)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(palette.accent.opacity(0.14), in: Capsule())
                    }
                }
            }
            .tint(palette.accent)
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var masterControlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: store.isEnabled ? "waveform.circle.fill" : "waveform.circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(store.isEnabled ? palette.accent : palette.inkMuted)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("伴读环境白噪音")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.inkPrimary)
                        if isThemeBound {
                            Text("主题联动")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.accent.opacity(0.14), in: Capsule())
                        }
                    }
                    Text(store.isEnabled ? "当前曲目：\(resolvedSound.name)" : "默读或听书底层混音 · 退出自动淡出")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Toggle("", isOn: Binding(
                    get: { store.isEnabled },
                    set: { enabled in
                        soundPlayer.setActiveThemePackID(activeThemePackID)
                        soundPlayer.setEnabled(enabled)
                    }
                ))
                .labelsHidden()
                .tint(palette.accent)
            }

            Divider().opacity(0.35)

            HStack(spacing: 10) {
                Image(systemName: "speaker.wave.1.fill")
                    .font(.caption)
                    .foregroundStyle(palette.inkMuted)
                Slider(
                    value: Binding(
                        get: { store.volume },
                        set: { soundPlayer.setVolume($0) }
                    ),
                    in: 0.05...1.0,
                    step: 0.02
                )
                .tint(palette.accent)
                Text("\(Int((store.volume * 100).rounded()))%")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(palette.inkSecondary)
                    .frame(width: 34, alignment: .trailing)
            }

            Text("阅读页内自动播放，退出阅读页自动淡出；若后台听书运行中则继续伴奏并随睡眠定时同步淡出。")
                .font(.caption2)
                .foregroundStyle(palette.inkMuted)

            if let playbackError = soundPlayer.lastPlaybackError {
                Label(playbackError, systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(palette.destructiveInk)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var builtInSoundscapesCard: some View {
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return VStack(alignment: .leading, spacing: 10) {
            Text("内置离线环境音")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(AmbientSoundItem.builtInItems) { item in
                    let isSelected = (resolvedSound.id == item.id)
                    Button {
                        soundPlayer.setActiveThemePackID(activeThemePackID)
                        soundPlayer.selectSound(item)
                        if !store.isEnabled {
                            soundPlayer.setEnabled(true)
                        }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.kind.systemImage)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(isSelected ? palette.accent : palette.inkSecondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                                    .lineLimit(1)
                                Text(item.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .background(
                            isSelected ? palette.accent.opacity(0.14) : palette.cardElevated,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(isSelected ? palette.accent : palette.cardBorder, lineWidth: isSelected ? 1.4 : 0.7)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }

    private var customAudioCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("自定义循环环境音（可随主题包导出）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.inkSecondary)

            ForEach(store.customItems) { item in
                let isSelected = (resolvedSound.id == item.id)
                HStack(spacing: 10) {
                    Button {
                        soundPlayer.setActiveThemePackID(activeThemePackID)
                        soundPlayer.selectSound(item)
                        if !store.isEnabled {
                            soundPlayer.setEnabled(true)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "waveform.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(isSelected ? palette.accent : palette.inkSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? palette.accent : palette.inkPrimary)
                                    .lineLimit(1)
                                Text(item.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                            Spacer(minLength: 6)
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button(role: .destructive) {
                        store.deleteCustomSound(item)
                        soundPlayer.syncPlayback()
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: 36, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除自定义环境音")
                }
                .padding(.horizontal, 12)
                .background(
                    isSelected ? palette.accent.opacity(0.10) : palette.cardElevated,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }

            Button {
                SystemFilePicker.present(contentTypes: audioFileTypes, allowsMultipleSelection: false) { urls in
                    guard let url = urls.first else { return }
                    do {
                        let imported = try store.importAudio(from: url)
                        soundPlayer.setActiveThemePackID(activeThemePackID)
                        soundPlayer.selectSound(imported)
                        if !store.isEnabled { soundPlayer.setEnabled(true) }
                        importMessage = "已导入并切换至「\(imported.name)」"
                    } catch {
                        importMessage = error.localizedDescription
                    }
                }
            } label: {
                Label("从「文件」导入环境音（MP3 / M4A / WAV）", systemImage: "square.and.arrow.down")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.accent)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(palette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(palette.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    )
            }
            .buttonStyle(.plain)

            if let importMessage {
                Text(importMessage)
                    .font(.caption2)
                    .foregroundStyle(palette.inkSecondary)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }
}

/// Compact row for `ThemeEditorView` allowing a custom theme pack to bind a dedicated ambient sound
/// that ships inside its `.qtheme` archive.
struct ThemeAmbientBindingCard: View {
    let packID: String
    let palette: AppSkinPalette

    @State private var soundPlayer = AmbientSoundPlayer.shared
    @State private var importError: String? = nil

    private var store: AmbientSoundStore { soundPlayer.store }

    private var boundItem: AmbientSoundItem? {
        guard let id = store.boundSoundID(forThemePackID: packID) else { return nil }
        return store.item(forID: id)
    }

    private var audioFileTypes: [UTType] {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav]
        if let caf = UTType(filenameExtension: "caf") { types.append(caf) }
        return types
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("主题专属伴读环境音", systemImage: "waveform.and.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.inkPrimary)
                Spacer()
                Menu {
                    Button {
                        store.bindSound(nil, forThemePackID: packID)
                        soundPlayer.syncPlayback()
                    } label: {
                        HStack {
                            Text("不绑定（跟随全局默认）")
                            if boundItem == nil { Image(systemName: "checkmark") }
                        }
                    }
                    Divider()
                    ForEach(store.allItems) { item in
                        Button {
                            store.bindSound(item.id, forThemePackID: packID)
                            soundPlayer.syncPlayback()
                        } label: {
                            HStack {
                                Text("\(item.name)（\(item.kind.badgeTitle)）")
                                if boundItem?.id == item.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    Divider()
                    Button {
                        SystemFilePicker.present(contentTypes: audioFileTypes, allowsMultipleSelection: false) { urls in
                            guard let url = urls.first else { return }
                            do {
                                let imported = try store.importAudio(from: url)
                                store.bindSound(imported.id, forThemePackID: packID)
                                soundPlayer.syncPlayback()
                                importError = nil
                            } catch {
                                importError = error.localizedDescription
                            }
                        }
                    } label: {
                        Label("从「文件」导入新音频...", systemImage: "plus")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(boundItem?.name ?? "不绑定")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 34)
                    .background(palette.accent.opacity(0.12), in: Capsule())
                }
                .frame(minHeight: 44)
            }

            if let boundItem {
                HStack(spacing: 8) {
                    Text("应用本主题时将联动切换默认曲目为「\(boundItem.name)」，导出 `.qtheme` 时自动打包。")
                        .font(.caption2)
                        .foregroundStyle(palette.inkMuted)
                    Spacer(minLength: 4)
                    Button {
                        soundPlayer.previewSound(boundItem)
                    } label: {
                        Label(soundPlayer.previewingSoundID == boundItem.id ? "停止" : "试听",
                              systemImage: soundPlayer.previewingSoundID == boundItem.id ? "stop.fill" : "play.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 9)
                            .frame(minHeight: 30)
                            .background(palette.accent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("绑定内置或自定义环境音后，换主题可同步切换默认氛围音，不主动打扰静音状态。")
                    .font(.caption2)
                    .foregroundStyle(palette.inkMuted)
            }

            if let importError {
                Text(importError)
                    .font(.caption2)
                    .foregroundStyle(palette.destructiveInk)
            }
        }
        .padding(14)
        .studyCard(palette, cornerRadius: 16)
    }
}
