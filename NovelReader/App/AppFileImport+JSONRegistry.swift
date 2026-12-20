import Foundation
import SwiftData

/// Context handed to each registered JSON import plugin.
@MainActor
struct JSONImportContext {
    let data: Data
    let parsedAny: Any?
    let parsedObject: [String: Any]?
    let fileName: String
    let lowerFileName: String
    let themeManager: ThemeManager
    let settings: ReaderSettingsStore
    let modelContext: ModelContext
    let ttsConfig: TTSEngineConfigStore?
}

/// Self-contained JSON import plugin handler registered in priority order.
/// Adding a new JSON import format only requires adding a handler here without touching
/// unrelated formats or external Share Extension / Files routing.
@MainActor
struct JSONImportHandler {
    let id: String
    let handle: @MainActor (JSONImportContext) throws -> (category: ExternalImportCategory, message: String)?
}

extension AppFileImport {
    /// Strips UTF-8 BOM, converts UTF-16/GB18030 text to UTF-8, and unwraps Markdown JSON code fences
    /// so external `.json` / `.txt` files exported from Android/Windows/AI decode cleanly.
    nonisolated static func normalizedJSONData(from rawData: Data) -> Data {
        var data = rawData
        if data.count >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF {
            data = data.dropFirst(3)
        }
        if (try? JSONSerialization.jsonObject(with: data)) != nil {
            return data
        }

        let text: String? = {
            if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
            if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
            let gbEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            if let gbk = String(data: data, encoding: String.Encoding(rawValue: gbEnc)) { return gbk }
            return nil
        }()

        guard let rawText = text?.trimmingCharacters(in: .whitespacesAndNewlines), !rawText.isEmpty else {
            return data
        }
        if let utf8 = rawText.data(using: .utf8), (try? JSONSerialization.jsonObject(with: utf8)) != nil {
            return utf8
        }
        // If the outer JSON container is an array (`[` appears before `{`), extract the full array first
        // so fenced multi-item JSON arrays (e.g. book source lists) are never truncated to their first object.
        let firstBracket = rawText.firstIndex(of: "[")
        let firstBrace = rawText.firstIndex(of: "{")
        if let start = firstBracket,
           (firstBrace == nil || start < firstBrace!),
           let end = rawText.lastIndex(of: "]"),
           start < end {
            let slice = String(rawText[start...end])
            if let sliceData = slice.data(using: .utf8), (try? JSONSerialization.jsonObject(with: sliceData)) != nil {
                return sliceData
            }
        }
        if let extracted = ThemeManager.extractJSONObjectString(from: rawText),
           let extractedData = extracted.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: extractedData)) != nil {
            return extractedData
        }
        if let start = firstBracket, let end = rawText.lastIndex(of: "]"), start < end {
            let slice = String(rawText[start...end])
            if let sliceData = slice.data(using: .utf8), (try? JSONSerialization.jsonObject(with: sliceData)) != nil {
                return sliceData
            }
        }
        return data
    }

    /// Ordered registry of JSON import handlers. Explicit structural schemas run before generic fallbacks.
    @MainActor
    static var registeredJSONHandlers: [JSONImportHandler] {
        [
            JSONImportHandler(id: "theme.explicit") { ctx in
                let looksLikeTheme = ctx.lowerFileName.contains(".qtheme")
                    || (ctx.parsedObject != nil && (
                        ctx.parsedObject?["chrome"] != nil
                        || ctx.parsedObject?["readerPaper"] != nil
                        || ctx.parsedObject?["baseSkin"] != nil
                        || ctx.parsedObject?["surfaceTokens"] != nil
                    ))
                guard looksLikeTheme else { return nil }
                let pack = try ctx.themeManager.importPackJSON(ctx.data)
                ctx.settings.appSkin = pack.baseSkin
                if let preset = pack.typographyPreset {
                    ctx.settings.applyTypographyPreset(preset)
                }
                return (.theme, "已导入并启用主题「\(pack.name)」")
            },
            JSONImportHandler(id: "customPackage") { ctx in
                guard let customPkgMsg = WiFiTransferView.tryImportCustomPackageJSON(ctx.data, fileName: ctx.fileName) else {
                    return nil
                }
                let category: ExternalImportCategory =
                    customPkgMsg.contains("小组件") ? .widget
                    : customPkgMsg.contains("启动动画") ? .launchAnimation
                    : .loadingAnimation
                return (category, customPkgMsg)
            },
            JSONImportHandler(id: "bookDetailTemplate") { ctx in
                guard BookDetailTemplateImportParser.looksLikeBookDetailTemplateJSON(ctx.parsedAny),
                      let imported = try? BookDetailTemplateStore.shared.importTemplates(
                        from: ctx.data,
                        defaultName: URL(fileURLWithPath: ctx.fileName).deletingPathExtension().lastPathComponent
                      ),
                      !imported.isEmpty else {
                    return nil
                }
                let msg = imported.count == 1
                    ? "已导入书籍详情页模板「\(imported[0].name)」至模板库"
                    : "已导入 \(imported.count) 套书籍详情页模板至模板库"
                return (.styleAsset, msg)
            },
            JSONImportHandler(id: "monthlyReportTemplate") { ctx in
                guard MonthlyReportTemplateImportParser.looksLikeMonthlyReportTemplateJSON(ctx.parsedAny),
                      let imported = try? MonthlyReportTemplateStore.shared.importTemplates(
                        from: ctx.data,
                        defaultName: URL(fileURLWithPath: ctx.fileName).deletingPathExtension().deletingPathExtension().lastPathComponent,
                        selectFirst: true
                      ),
                      !imported.isEmpty else {
                    return nil
                }
                let msg = imported.count == 1
                    ? "已导入并启用月报模板「\(imported[0].name)」"
                    : "已导入 \(imported.count) 套自定义月报模板"
                return (.styleAsset, msg)
            },
            JSONImportHandler(id: "legadoBookSource") { ctx in
                guard let sources = try? LegadoBookSource.decodeSources(from: ctx.data), !sources.isEmpty else {
                    return nil
                }
                let msg = try WiFiTransferView.importBookSources(sources, into: ctx.modelContext)
                return (.bookSource, msg)
            },
            JSONImportHandler(id: "legadoHttpTTS") { ctx in
                guard looksLikeLegadoHttpTTSJSON(ctx.parsedAny),
                      let rawJSON = String(data: ctx.data, encoding: .utf8) else {
                    return nil
                }
                let voiceStore = ctx.ttsConfig ?? TTSEngineConfigStore()
                let importedVoices = voiceStore.importLegadoHttpTTSProfiles(rawJSON)
                guard !importedVoices.isEmpty else { return nil }
                let firstName = importedVoices[0].name
                let msg = importedVoices.count == 1
                    ? "已导入自定义听书语音「\(firstName)」"
                    : "已导入 \(importedVoices.count) 条自定义听书语音接口"
                return (.ttsVoice, msg)
            },
            JSONImportHandler(id: "replaceRules") { ctx in
                guard let rules = try? ReplaceRuleEngine.decodeLegadoRules(from: ctx.data), !rules.isEmpty else {
                    return nil
                }
                let msg = try ReplaceRuleImporter.importRules(rules, into: ctx.modelContext).message
                return (.replaceRule, msg)
            },
            JSONImportHandler(id: "externalStyles") { ctx in
                let baseName = URL(fileURLWithPath: ctx.fileName).deletingPathExtension().lastPathComponent
                guard let entries = try? ExternalStylesImporter.parse(data: ctx.data, defaultName: baseName),
                      !entries.isEmpty else {
                    return nil
                }
                var savedCount = 0
                for entry in entries {
                    if (try? ctx.themeManager.assetStore.saveLibraryCSS(
                        name: entry.name,
                        rawCSS: entry.css,
                        scope: entry.scope,
                        groupName: entries.count > 1 ? baseName : nil
                    )) != nil {
                        savedCount += 1
                    }
                }
                guard savedCount > 0 else { return nil }
                return (.styleAsset, "已导入样式预设（共 \(savedCount) 条至主题素材库）")
            },
            JSONImportHandler(id: "theme.fallback") { ctx in
                guard let pack = try? ctx.themeManager.importPackJSON(ctx.data) else {
                    return nil
                }
                ctx.settings.appSkin = pack.baseSkin
                if let preset = pack.typographyPreset {
                    ctx.settings.applyTypographyPreset(preset)
                }
                return (.theme, "已导入并启用主题「\(pack.name)」")
            }
        ]
    }

    /// Unified JSON dispatcher returning a human-readable summary string (used by Wi-Fi transfer).
    @MainActor
    static func commitJSONData(
        _ rawData: Data,
        fileName: String,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        modelContext: ModelContext
    ) throws -> String {
        try commitJSONDataClassified(
            rawData,
            fileName: fileName,
            themeManager: themeManager,
            settings: settings,
            modelContext: modelContext
        ).message
    }

    /// Unified JSON dispatcher backed by `registeredJSONHandlers`.
    @MainActor
    static func commitJSONDataClassified(
        _ rawData: Data,
        fileName: String,
        themeManager: ThemeManager,
        settings: ReaderSettingsStore,
        modelContext: ModelContext,
        ttsConfig: TTSEngineConfigStore? = nil
    ) throws -> (category: ExternalImportCategory, message: String) {
        let data = normalizedJSONData(from: rawData)
        let parsedAny = try? JSONSerialization.jsonObject(with: data)
        let context = JSONImportContext(
            data: data,
            parsedAny: parsedAny,
            parsedObject: parsedAny as? [String: Any],
            fileName: fileName,
            lowerFileName: fileName.lowercased(),
            themeManager: themeManager,
            settings: settings,
            modelContext: modelContext,
            ttsConfig: ttsConfig
        )

        for handler in registeredJSONHandlers {
            if let result = try handler.handle(context) {
                return result
            }
        }

        throw BookProviderError.parseError("无法识别 JSON 文件格式（支持书源 3.0、主题配置、听书语音接口、替换规则、样式预设、动效与手帐组件）")
    }
}
