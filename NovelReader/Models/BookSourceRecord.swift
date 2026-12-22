import Foundation
import SwiftData

struct BookSourceParseCache {
    private var lastRawJSONLength: Int = -1
    private var lastRawJSONDigest: UInt64 = 0
    private var lastRawJSON: String?
    private var didAttempt = false
    private var parsed: LegadoBookSource?

    mutating func source(
        for rawJSON: String,
        decode: (String) -> LegadoBookSource? = { try? JSONDecoder().decode(LegadoBookSource.self, from: Data($0.utf8)) }
    ) -> LegadoBookSource? {
        if didAttempt, lastRawJSON == rawJSON { return parsed }
        lastRawJSON = rawJSON
        lastRawJSONLength = rawJSON.utf8.count
        lastRawJSONDigest = Self.fnv1a64(rawJSON)
        didAttempt = true
        parsed = decode(rawJSON)
        return parsed
    }

    mutating func digest(for rawJSON: String) -> (length: Int, hash: UInt64) {
        if lastRawJSONLength >= 0, lastRawJSON == rawJSON {
            return (lastRawJSONLength, lastRawJSONDigest)
        }
        let len = rawJSON.utf8.count
        let hash = Self.fnv1a64(rawJSON)
        lastRawJSON = rawJSON
        lastRawJSONLength = len
        lastRawJSONDigest = hash
        return (len, hash)
    }

    private static func fnv1a64(_ text: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }
}

struct BookSourceRuleSignature: Hashable {
    let sourceURL: String
    let enabled: Bool
    let rawJSONByteCount: Int
    let rawJSONDigest: UInt64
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
        let info = parseCache.digest(for: rawJSON)
        return BookSourceRuleSignature(
            sourceURL: sourceURL,
            enabled: enabled,
            rawJSONByteCount: info.length,
            rawJSONDigest: info.hash
        )
    }
}
