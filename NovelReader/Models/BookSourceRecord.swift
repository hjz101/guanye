import Foundation
import SwiftData

struct BookSourceParseCache {
    private var lastRawJSON: String?
    private var didAttempt = false
    private var parsed: LegadoBookSource?

    mutating func source(
        for rawJSON: String,
        decode: (String) -> LegadoBookSource? = { try? JSONDecoder().decode(LegadoBookSource.self, from: Data($0.utf8)) }
    ) -> LegadoBookSource? {
        if didAttempt, lastRawJSON == rawJSON { return parsed }
        lastRawJSON = rawJSON
        didAttempt = true
        parsed = decode(rawJSON)
        return parsed
    }
}

struct BookSourceRuleSignature: Hashable {
    let sourceURL: String
    let enabled: Bool
    let rawJSON: String
}

@Model
final class BookSourceRecord {
    @Attribute(.unique) var sourceURL: String
    var name: String
    var groupName: String
    var enabled: Bool
    var rawJSON: String
    var updatedAt: Date
    @Transient private var parseCache = BookSourceParseCache()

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
        parseCache.source(for: rawJSON)
    }

    var discoverySignature: BookSourceRuleSignature {
        BookSourceRuleSignature(sourceURL: sourceURL, enabled: enabled, rawJSON: rawJSON)
    }
}
