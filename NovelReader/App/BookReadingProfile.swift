import Foundation

/// Per-book typography, layout, script conversion, purification, and TTS voice overrides.
/// Stored in `ReaderSettingsStore` keyed by `Book.id.uuidString`; books without an entry
/// transparently inherit global reader & TTS settings.
struct BookReadingProfile: Codable, Equatable, Sendable {
    var fontFamily: ReaderFontFamily
    var customFontPostScriptName: String
    var fontSize: Double
    var lineSpacing: Double
    var paragraphSpacing: Double
    var leftMargin: Double
    var rightMargin: Double
    var topMargin: Double
    var bottomMargin: Double
    var letterSpacing: Double
    var firstLineIndentEnabled: Bool
    var textAlignment: ReaderTextAlignment
    var pageTurnMode: PageTurnMode
    var chineseScriptMode: ChineseScriptMode
    var replaceRulesEnabled: Bool
    /// Optional per-book narration voice & scene overrides (nil / empty = inherit global settings).
    var ttsSystemVoiceID: String?
    var ttsEdgeVoiceID: String?
    var ttsOpenAIVoice: String?
    var ttsCustomHTTPProfileID: String?
    var preferredAmbientSoundID: String?

    init(
        fontFamily: ReaderFontFamily,
        customFontPostScriptName: String = "",
        fontSize: Double = 19,
        lineSpacing: Double = 10,
        paragraphSpacing: Double = 14,
        leftMargin: Double = 22,
        rightMargin: Double = 22,
        topMargin: Double = 14,
        bottomMargin: Double = 14,
        letterSpacing: Double = 0.3,
        firstLineIndentEnabled: Bool = true,
        textAlignment: ReaderTextAlignment = .justified,
        pageTurnMode: PageTurnMode = .curl,
        chineseScriptMode: ChineseScriptMode = .original,
        replaceRulesEnabled: Bool = true,
        ttsSystemVoiceID: String? = nil,
        ttsEdgeVoiceID: String? = nil,
        ttsOpenAIVoice: String? = nil,
        ttsCustomHTTPProfileID: String? = nil,
        preferredAmbientSoundID: String? = nil
    ) {
        self.fontFamily = fontFamily
        self.customFontPostScriptName = customFontPostScriptName
        self.fontSize = fontSize
        self.lineSpacing = lineSpacing
        self.paragraphSpacing = paragraphSpacing
        self.leftMargin = leftMargin
        self.rightMargin = rightMargin
        self.topMargin = topMargin
        self.bottomMargin = bottomMargin
        self.letterSpacing = letterSpacing
        self.firstLineIndentEnabled = firstLineIndentEnabled
        self.textAlignment = textAlignment
        self.pageTurnMode = pageTurnMode
        self.chineseScriptMode = chineseScriptMode
        self.replaceRulesEnabled = replaceRulesEnabled
        self.ttsSystemVoiceID = ttsSystemVoiceID
        self.ttsEdgeVoiceID = ttsEdgeVoiceID
        self.ttsOpenAIVoice = ttsOpenAIVoice
        self.ttsCustomHTTPProfileID = ttsCustomHTTPProfileID
        self.preferredAmbientSoundID = preferredAmbientSoundID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fontFamily = (try? c.decode(ReaderFontFamily.self, forKey: .fontFamily)) ?? .songti
        customFontPostScriptName = (try? c.decode(String.self, forKey: .customFontPostScriptName)) ?? ""
        fontSize = (try? c.decode(Double.self, forKey: .fontSize)) ?? 19
        lineSpacing = (try? c.decode(Double.self, forKey: .lineSpacing)) ?? 10
        paragraphSpacing = (try? c.decode(Double.self, forKey: .paragraphSpacing)) ?? 14
        leftMargin = (try? c.decode(Double.self, forKey: .leftMargin)) ?? 22
        rightMargin = (try? c.decode(Double.self, forKey: .rightMargin)) ?? 22
        topMargin = (try? c.decode(Double.self, forKey: .topMargin)) ?? 14
        bottomMargin = (try? c.decode(Double.self, forKey: .bottomMargin)) ?? 14
        letterSpacing = (try? c.decode(Double.self, forKey: .letterSpacing)) ?? 0.3
        firstLineIndentEnabled = (try? c.decode(Bool.self, forKey: .firstLineIndentEnabled)) ?? true
        textAlignment = (try? c.decode(ReaderTextAlignment.self, forKey: .textAlignment)) ?? .justified
        pageTurnMode = (try? c.decode(PageTurnMode.self, forKey: .pageTurnMode)) ?? .curl
        chineseScriptMode = (try? c.decode(ChineseScriptMode.self, forKey: .chineseScriptMode)) ?? .original
        replaceRulesEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .replaceRulesEnabled)) ?? true
        ttsSystemVoiceID = try? c.decodeIfPresent(String.self, forKey: .ttsSystemVoiceID)
        ttsEdgeVoiceID = try? c.decodeIfPresent(String.self, forKey: .ttsEdgeVoiceID)
        ttsOpenAIVoice = try? c.decodeIfPresent(String.self, forKey: .ttsOpenAIVoice)
        ttsCustomHTTPProfileID = try? c.decodeIfPresent(String.self, forKey: .ttsCustomHTTPProfileID)
        preferredAmbientSoundID = try? c.decodeIfPresent(String.self, forKey: .preferredAmbientSoundID)
    }
}
