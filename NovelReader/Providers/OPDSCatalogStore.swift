import Foundation

/// One OPDS 1.2 navigation or acquisition entry.
struct OPDSEntry: Equatable, Sendable, Identifiable {
    enum LinkRelation: String, Sendable {
        case navigation
        case acquisition
        case search
        case image
        case alternate
        case other
    }

    let id: String
    let title: String
    let subtitle: String
    /// Absolute URL of a child catalog, or a downloadable file.
    let links: [OPDSLink]
    let updated: String?

    var navigationLinks: [OPDSLink] { links.filter { $0.relation == .navigation } }
    var acquisitionLinks: [OPDSLink] { links.filter { $0.relation == .acquisition } }
    var thumbnail: OPDSLink? { links.first { $0.relation == .image } }
}

struct OPDSLink: Equatable, Sendable {
    let href: String
    let relation: OPDSEntry.LinkRelation
    let mediaType: String?
    let title: String?

    /// Resolves a possibly relative href against the feed URL.
    func absolute(relativeTo feedURL: URL) -> URL? {
        URL(string: href, relativeTo: feedURL)?.absoluteURL
    }
}

struct OPDSFeed: Equatable, Sendable {
    let title: String
    let entries: [OPDSEntry]
    /// OpenSearch URL template (`{searchTerms}` placeholder), if advertised.
    var searchTemplate: String?
    let nextPage: String?
    /// An OpenSearch description document must be fetched before it can supply a template.
    var searchDescription: String? = nil
    /// The final response URL is the base for links after an HTTP redirect.
    var sourceURL: URL? = nil
}

/// Parses an OPDS 1.2 Atom feed with Foundation's `XMLParser`.
///
/// Atom is XML, not HTML; using the HTML-oriented SwiftSoup here would silently break namespaced
/// elements and self-closing tags. `XMLParser` is zero-dependency and namespace-agnostic.
final class OPDSFeedParser: NSObject, XMLParserDelegate, @unchecked Sendable {
    private var feedTitle = ""
    private var entries: [OPDSEntry] = []
    private var searchTemplate: String?
    private var searchDescription: String?
    private var nextPage: String?

    private var currentEntry: [String: Any]?
    private var currentLink: [String: String]?
    private var textBuffer = ""
    private var elementStack: [String] = []
    private var sawFeed = false

    static func parse(data: Data) -> OPDSFeed? {
        let parser = OPDSFeedParser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        guard xml.parse(), parser.sawFeed else { return nil }
        var feed = OPDSFeed(
            title: parser.feedTitle,
            entries: parser.entries,
            searchTemplate: parser.searchTemplate,
            nextPage: parser.nextPage
        )
        feed.searchDescription = parser.searchDescription
        return feed
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let local = OPDSFeedParser.localName(elementName)
        elementStack.append(local)
        if local == "feed" { sawFeed = true }
        switch local {
        case "entry":
            currentEntry = ["id": "", "title": "", "subtitle": "", "updated": "", "links": []]
        case "link":
            currentLink = attributes
        default:
            break
        }
        textBuffer = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let local = OPDSFeedParser.localName(elementName)
        defer { if !elementStack.isEmpty { elementStack.removeLast() } }
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if local == "link", let link = currentLink {
            // Entry-level link: append to the entry under construction.
            if var entry = currentEntry {
                let existing = entry["links"] as? [[String: String]] ?? []
                entry["links"] = existing + [link]
                currentEntry = entry
            } else {
                // Feed-level link: OpenSearch description or pagination.
                let rel = link["rel"] ?? ""
                let type = link["type"] ?? ""
                if rel == "search", type.contains("opensearchdescription") { searchDescription = link["href"] }
                else if rel == "search", link["href"]?.contains("{searchTerms") == true { searchTemplate = link["href"] }
                else if rel == "next" { nextPage = link["href"] }
            }
            currentLink = nil
        } else if local == "title", elementStack.count <= 2 {
            // Feed-level title (stack is feed → title, no entry open).
            feedTitle = trimmed
        } else if var entry = currentEntry {
            switch local {
            case "title": entry["title"] = trimmed
            case "id": entry["id"] = trimmed
            case "subtitle", "summary": entry["subtitle"] = trimmed
            case "updated": entry["updated"] = trimmed
            case "entry":
                self.entries.append(Self.makeEntry(from: entry))
                self.currentEntry = nil
                textBuffer = ""
                return
            default: break
            }
            currentEntry = entry
        }
        textBuffer = ""
    }

    private static func makeEntry(from raw: [String: Any]) -> OPDSEntry {
        let links = (raw["links"] as? [[String: String]] ?? []).compactMap { dict -> OPDSLink? in
            guard let href = dict["href"], !href.isEmpty else { return nil }
            let rawRel = dict["rel"] ?? ""
            let rel: OPDSEntry.LinkRelation
            if rawRel.contains("acquisition") { rel = .acquisition }
            else if rawRel.contains("image") || rawRel.contains("thumbnail") { rel = .image }
            else if rawRel == "search" { rel = .search }
            else if rawRel == "subsection" || rawRel == "navigation" || rawRel == "http://opds-spec.org/group" { rel = .navigation }
            else if rawRel == "alternate" { rel = .alternate }
            else { rel = .other }
            return OPDSLink(href: href, relation: rel, mediaType: dict["type"], title: dict["title"])
        }
        return OPDSEntry(
            id: (raw["id"] as? String ?? UUID().uuidString),
            title: raw["title"] as? String ?? "未命名",
            subtitle: raw["subtitle"] as? String ?? "",
            links: links,
            updated: raw["updated"] as? String
        )
    }

    private static func localName(_ qualified: String) -> String {
        qualified.components(separatedBy: ":").last ?? qualified
    }
}

/// Selects OPDS search results rather than an HTML or navigation search endpoint.
final class OPDSOpenSearchParser: NSObject, XMLParserDelegate {
    private var sawDescription = false
    private var template: String?
    private var priority = 0

    static func template(data: Data, relativeTo descriptionURL: URL) -> String? {
        let delegate = OPDSOpenSearchParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), delegate.sawDescription, let template = delegate.template,
              let absolute = URL(string: template, relativeTo: descriptionURL)?.absoluteURL else { return nil }
        return absolute.absoluteString
            .replacingOccurrences(of: "%7B", with: "{")
            .replacingOccurrences(of: "%7D", with: "}")
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        if local == "OpenSearchDescription" { sawDescription = true }
        guard sawDescription, local == "Url",
              (attributes["method"] ?? "GET").uppercased() == "GET",
              (attributes["rel"] ?? "results").split(separator: " ").contains("results"),
              let type = attributes["type"]?.lowercased(),
              type.split(separator: ";").first?.trimmingCharacters(in: .whitespaces) == "application/atom+xml",
              let candidate = attributes["template"], candidate.contains("{searchTerms") else { return }
        let parameters = type.split(separator: ";").dropFirst().reduce(into: [String: String]()) { result, item in
            let pair = item.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            if pair.count == 2 { result[pair[0]] = pair[1] }
        }
        guard parameters["profile"] == nil || parameters["profile"] == "opds-catalog", parameters["kind"] != "navigation" else { return }
        let candidatePriority = parameters["kind"] == "acquisition" ? 3 : (parameters["profile"] == "opds-catalog" ? 2 : 1)
        if candidatePriority > priority {
            template = candidate
            priority = candidatePriority
        }
    }
}

enum OPDSCatalogRules {
    /// Basic Auth credentials may only travel over HTTPS (mirrors the WebDAV policy).
    static func isSafe(credentialsURL url: URL, hasCredentials: Bool) -> Bool {
        !hasCredentials || url.scheme?.lowercased() == "https"
    }

    static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        func port(_ url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80) }
        return lhs.scheme?.lowercased() == rhs.scheme?.lowercased()
            && lhs.host?.lowercased() == rhs.host?.lowercased() && port(lhs) == port(rhs)
    }

    static func fileExtension(mediaType: String?) -> String? {
        switch mediaType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "application/epub+zip": return "epub"
        case "application/pdf": return "pdf"
        case "text/plain": return "txt"
        case "application/vnd.comicbook+zip", "application/x-cbz": return "cbz"
        default: return nil
        }
    }

    static let supportedExtensions: Set<String> = ["epub", "pdf", "txt", "cbz"]

    static func supportedAcquisitionLink(in entry: OPDSEntry, relativeTo feedURL: URL) -> OPDSLink? {
        var responseIdentifiedLink: OPDSLink?
        for link in entry.acquisitionLinks {
            guard let url = link.absolute(relativeTo: feedURL) else { continue }
            if fileExtension(mediaType: link.mediaType) != nil { return link }
            guard isGenericMediaType(link.mediaType) else { continue }
            if supportedExtensions.contains(url.pathExtension.lowercased()) { return link }
            // A generic, extensionless link can be identified from the download response.
            // Prefer a later link with a known supported format before using this fallback.
            if responseIdentifiedLink == nil { responseIdentifiedLink = link }
        }
        return responseIdentifiedLink
    }

    static func isGenericMediaType(_ type: String?) -> Bool {
        guard let type = type?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() else { return true }
        return ["application/octet-stream", "binary/octet-stream", "application/zip"].contains(type)
    }

    /// Expands OpenSearch parameters without allowing a search term to alter the URL structure.
    static func searchURL(template: String, terms: String, relativeTo feedURL: URL) -> URL? {
        guard template.contains("{searchTerms}") || template.contains("{searchTerms?}") else { return nil }
        let encoded = terms.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? terms
        var filled = template.replacingOccurrences(of: "{searchTerms}", with: encoded).replacingOccurrences(of: "{searchTerms?}", with: encoded)
        let defaults = ["startIndex": "1", "startPage": "1", "count": "20", "language": "*", "inputEncoding": "UTF-8", "outputEncoding": "UTF-8"]
        for (key, value) in defaults {
            filled = filled.replacingOccurrences(of: "{\(key)}", with: value).replacingOccurrences(of: "{\(key)?}", with: value)
        }
        filled = filled.replacingOccurrences(of: #"\{[^{}]+\?\}"#, with: "", options: .regularExpression)
        guard !filled.contains("{"), !filled.contains("}") else { return nil }
        return URL(string: filled, relativeTo: feedURL)?.absoluteURL
    }
}
