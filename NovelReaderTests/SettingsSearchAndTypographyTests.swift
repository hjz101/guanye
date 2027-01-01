import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import NovelReader

@Suite("设置全局搜索与出版级中文精排")
struct SettingsSearchAndTypographyTests {

    @Test("SettingsSearchCatalog 支持中英文多词检索并覆盖全部核心路由")
    func settingsCatalogSearchMatchesKeywordsAndTitles() {
        let backupHits = SettingsSearchCatalog.search("加密 备份")
        #expect(backupHits.first?.target == .route(.timeMachine))

        let typographyHits = SettingsSearchCatalog.search("盘古")
        #expect(typographyHits.first?.target == .typographySheet)

        let ttsHits = SettingsSearchCatalog.search("tts")
        #expect(ttsHits.contains(where: { $0.target == .route(.ttsEngine) }))

        let mobiHits = SettingsSearchCatalog.search("azw3")
        #expect(mobiHits.contains(where: { $0.target == .route(.wifiTransfer) }))

        let dockHits = SettingsSearchCatalog.search("底栏")
        #expect(dockHits.contains(where: { $0.id == "tabBarVisibility" }))

        #expect(SettingsSearchCatalog.search("   ").isEmpty)
        #expect(SettingsSearchCatalog.search("不存在的随机设置词xyz").isEmpty)
    }

    @Test("CJKTypographyKernEngine 施加盘古之白与标点挤压且不改变 UTF-16 字符偏移")
    func editorialKerningPreservesUTF16OffsetsAndAppliesExpectedKern() {
        let text = "他在iOS26上说：“《三体》真好看。”"
        let attributed = NSMutableAttributedString(string: text)
        let originalLength = attributed.length

        CJKTypographyKernEngine.applyEditorialKerning(
            to: attributed,
            baseLetterSpacing: 0.5,
            fontSize: 20,
            panguSpacing: true,
            punctuationCompression: true
        )

        // Zero character insertion/deletion
        #expect(attributed.length == originalLength)
        #expect(attributed.string == text)

        // "在" (index 1) followed by "i" -> positive pangu kern (0.5 + 3.2 = 3.7)
        let panguBefore = attributed.attribute(.kern, at: 1, effectiveRange: nil) as? CGFloat
        #expect(panguBefore != nil && panguBefore! > 3.0)

        // "6" (index 6) followed by "上" -> positive pangu kern
        let panguAfter = attributed.attribute(.kern, at: 6, effectiveRange: nil) as? CGFloat
        #expect(panguAfter != nil && panguAfter! > 3.0)

        // "：" followed by "“" -> negative squeeze kern (0.5 - 7.2 = -6.7)
        let colonIdx = (text as NSString).range(of: "：").location
        let colonSqueeze = attributed.attribute(.kern, at: colonIdx, effectiveRange: nil) as? CGFloat
        #expect(colonSqueeze != nil && colonSqueeze! < -5.0)

        // "“" followed by "《" -> negative squeeze kern
        let openQuoteIdx = (text as NSString).range(of: "“").location
        let quoteSqueeze = attributed.attribute(.kern, at: openQuoteIdx, effectiveRange: nil) as? CGFloat
        #expect(quoteSqueeze != nil && quoteSqueeze! < -5.0)

        // "。" (index 17) followed by "”" -> negative squeeze kern
        let periodIdx = (text as NSString).range(of: "。").location
        let periodSqueeze = attributed.attribute(.kern, at: periodIdx, effectiveRange: nil) as? CGFloat
        #expect(periodSqueeze != nil && periodSqueeze! < -5.0)

        // Disabled toggles leave attributes clean
        let disabledAttr = NSMutableAttributedString(string: text)
        CJKTypographyKernEngine.applyEditorialKerning(
            to: disabledAttr,
            baseLetterSpacing: 0,
            fontSize: 20,
            panguSpacing: false,
            punctuationCompression: false
        )
        #expect(disabledAttr.attribute(.kern, at: 1, effectiveRange: nil) == nil)
        #expect(disabledAttr.attribute(.kern, at: periodIdx, effectiveRange: nil) == nil)
    }
}
