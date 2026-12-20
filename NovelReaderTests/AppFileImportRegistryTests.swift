import Foundation
import Testing
@testable import NovelReader

@MainActor
struct AppFileImportRegistryTests {

    @Test("Registered JSON import handlers preserve explicit priority ordering with unique IDs")
    func registeredHandlersHaveExpectedPriorityAndUniqueness() {
        let ids = AppFileImport.registeredJSONHandlers.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.first == "theme.explicit")
        #expect(ids.last == "theme.fallback")
        #expect(ids.contains("bookDetailTemplate"))
        #expect(ids.contains("monthlyReportTemplate"))
        #expect(ids.contains("legadoBookSource"))
        #expect(ids.contains("legadoHttpTTS"))
        #expect(ids.contains("replaceRules"))
    }

    @Test("normalizedJSONData strips UTF-8 BOM and unwraps Markdown JSON fences")
    func normalizedJSONDataHandlesBOMAndMarkdownFences() {
        var bomData = Data([0xEF, 0xBB, 0xBF])
        bomData.append(Data("{\"bookSourceName\":\"测试源\"}".utf8))
        let cleanedBOM = AppFileImport.normalizedJSONData(from: bomData)
        let obj = try? JSONSerialization.jsonObject(with: cleanedBOM) as? [String: Any]
        #expect(obj?["bookSourceName"] as? String == "测试源")

        let fenced = Data("```json\n[{\"bookSourceName\":\"围栏源\"}]\n```".utf8)
        let cleanedFence = AppFileImport.normalizedJSONData(from: fenced)
        let arr = try? JSONSerialization.jsonObject(with: cleanedFence) as? [[String: Any]]
        #expect(arr?.first?["bookSourceName"] as? String == "围栏源")
    }
}
