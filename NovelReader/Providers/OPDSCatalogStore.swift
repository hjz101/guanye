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
    let searchTemplate: String?
    let nextPage: String?
}

/// Parses an OPDS 1.2 Atom feed with Foundation's `XMLParser`.
///
/// Atom is XML, not HTML; using the HTML-oriented SwiftSoup here would silently break namespaced
/// elements and self-closing tags. `XMLParser` is zero-dependency and namespace-agnostic.
final class OPDSFeedParser: NSObject, XMLParserDelegate, @unchecked Sendable {
    private var feedTitle = ""
    private var entries: [OPDSEntry] = []
    private var searchTemplate: String?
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
        return OPDSFeed(
            title: parser.feedTitle,
            entries: parser.entries,
            searchTemplate: parser.searchTemplate,
            nextPage: parser.nextPage
        )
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
                if type.contains("opensearchdescription") { searchTemplate = link["href"] }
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

enum OPDSCatalogRules {
    /// Basic Auth credentials may only travel over HTTPS (mirrors the WebDAV policy).
    static func isSafe(credentialsURL url: URL, hasCredentials: Bool) -> Bool {
        !hasCredentials || url.scheme?.lowercased() == "https"
    }

    /// Builds an OpenSearch query URL. Returns nil when the template has no `{searchTerms}`.
    static func searchURL(template: String, terms: String, relativeTo feedURL: URL) -> URL? {
        guard template.contains("{searchTerms}") else { return nil }
        let encoded = terms.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? terms
        let filled = template.replacingOccurrences(of: "{searchTerms}", with: encoded)
        return URL(string: filled, relativeTo: feedURL)?.absoluteURL
    }
}
