import Foundation

enum BookSourceJSONExport {
    struct Entry {
        let rawJSON: String
        let enabled: Bool
        let group: String
    }

    /// Preserve unknown Legado extensions. Re-encoding the lenient model would lose them.
    static func encode(_ entries: [Entry]) throws -> Data {
        guard !entries.isEmpty else { throw BookProviderError.parseError("当前筛选下没有可导出的书源") }
        var objects: [[String: Any]] = []
        for (index, entry) in entries.enumerated() {
            let data = Data(entry.rawJSON.utf8)
            guard (try? JSONDecoder().decode(LegadoBookSource.self, from: data)) != nil,
                  var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw BookProviderError.parseError("第 \(index + 1) 条书源 JSON 无效，请修复后导出")
            }
            object["enabled"] = entry.enabled
            object["bookSourceGroup"] = entry.group
            objects.append(object)
        }
        return try JSONSerialization.data(withJSONObject: objects, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}
