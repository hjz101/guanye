import Foundation
import SwiftSoup

/// An ordered inline illustration inside an EPUB XHTML chapter.
struct EPUBIllustration: Equatable, Sendable {
    /// Relative path inside the extracted EPUB directory (decoded, sandbox-safe).
    let relativePath: String
    /// Ordinal among illustrations in the chapter, used to place the `[图N]` marker.
    let ordinal: Int

    var marker: String { "［插图\(ordinal + 1)］" }
}

/// Finds `<img src>` entries in document order, resolving relative paths and percent encoding.
///
/// Kept separate from the renderer so the tricky path cases are unit-tested: `../Images/cover.jpg`,
/// `Images/a%20b.png`, absolute paths and `data:` URLs are all handled deterministically.
enum EPUBIllustrationResolver {
    static func illustrations(in xhtml: String) -> [String] {
        guard let doc = try? SwiftSoup.parse(xhtml) else { return [] }
        var sources: [String] = []
        for image in (try? doc.select("img").array()) ?? [] {
            guard let src = try? image.attr("src"), !src.isEmpty else { continue }
            sources.append(src)
        }
        return sources
    }

    /// Resolves one `src` reference against the chapter's directory.
    /// Returns nil for non-local references (http, data:, anchors) or paths that escape `root`.
    static func resolve(
        _ reference: String,
        relativeTo chapterDirectory: URL,
        root: URL
    ) -> String? {
        let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(":"),           // scheme (http:, data:, file:)
              !trimmed.hasPrefix("#"),           // fragment
              !trimmed.hasPrefix("//") else { return nil }
        // Strip a query/fragment before decoding so `a.png?v=1` resolves to `a.png`.
        let withoutQuery = trimmed.components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? trimmed
        let decoded = withoutQuery.removingPercentEncoding ?? withoutQuery
        guard !decoded.hasPrefix("/"), !decoded.contains("\\"), !decoded.contains("\0") else { return nil }

        let resolved = chapterDirectory.appendingPathComponent(decoded).standardizedFileURL
        let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
        let resolvedPath = resolved.resolvingSymlinksInPath().path
        guard resolvedPath.hasPrefix(rootPath + "/") else { return nil }

        // Return the path relative to the EPUB root, using `/` separators.
        let relative = String(resolvedPath.dropFirst(rootPath.count + 1))
        return relative
    }

    /// Full ordered list of illustrations for a chapter, with resolved sandbox paths.
    static func illustrations(
        in xhtml: String,
        chapterDirectory: URL,
        root: URL
    ) -> [EPUBIllustration] {
        illustrations(in: xhtml).compactMap { resolve($0, relativeTo: chapterDirectory, root: root) }
            .enumerated().map { EPUBIllustration(relativePath: $0.element, ordinal: $0.offset) }
    }
}
