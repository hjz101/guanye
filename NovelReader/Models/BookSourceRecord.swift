import Foundation
import SwiftData

@Model
final class BookSourceRecord {
    @Attribute(.unique) var sourceURL: String
    var name: String
    var groupName: String
    var enabled: Bool
    var rawJSON: String
    var updatedAt: Date

    init(
        sourceURL: String,
        name: String,
        groupName: String = "",
        enabled: Bool = true,
        rawJSON: String,
        updatedAt: Date = .now
    ) {
        self.sourceURL = sourceURL
        self.name = name
        self.groupName = groupName
        self.enabled = enabled
        self.rawJSON = rawJSON
        self.updatedAt = updatedAt
    }

    var parsedSource: LegadoBookSource? {
        guard let data = rawJSON.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(LegadoBookSource.self, from: data)
    }
}
