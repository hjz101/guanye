import Foundation
import SwiftData

struct BookSourceParseCache {
    private var lastDigestRawJSONLength: Int = -1
    private var lastDigestRawJSONHash: UInt64 = 0
    private var lastDigestRawJSON: String?
    private var lastParsedRawJSON: String?
    private var didAttempt = false
    private var parsed: LegadoBookSource?

    mutating func source(
        for rawJSON: String,
        decode: (String) -> LegadoBookSource? = { try? JSONDecoder().decode(LegadoBookSource.self, from: Data($0.utf8)) }
    ) -> LegadoBookSource? {
        if didAttempt, lastParsedRawJSON == rawJSON { return parsed }
        lastParsedRawJSON = rawJSON
        didAttempt = true
        parsed = decode(rawJSON)
        return parsed
    }

    mutating func digest(for rawJSON: String) -> (length: Int, hash: UInt64) {
        if lastDigestRawJSONLength >= 0, lastDigestRawJSON == rawJSON {
            return (lastDigestRawJSONLength, lastDigestRawJSONHash)
        }
        let len = rawJSON.utf8.count
        let hash = Self.fnv1a64(rawJSON)
        lastDigestRawJSON = rawJSON
        lastDigestRawJSONLength = len
        lastDigestRawJSONHash = hash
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
    #Index<BookSourceRecord>([\.enabled, \.updatedAt])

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
