import Foundation

public struct LetterboxdRSSItem: Equatable, Identifiable, Sendable {
    public enum Kind: String, Sendable { case diary, review, list, unknown }
    public let id: String
    public let kind: Kind
    public let title: String
    public let link: URL?
    public let filmTitle: String?
    public let filmYear: Int?
    public let memberRating: Double?
    public let watchedDate: String?
    public let publishedAt: Date?
}

/// RSS feed URL builder/parser for a member who explicitly imports their own feed.
/// This intentionally does not crawl profiles, lists, or other members' content.
public enum LetterboxdRSS {
    public static let maximumBytes = 2 * 1024 * 1024
    public static let maximumItems = 100

    public static func feedURL(username: String) throws -> URL {
        let value = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...50).contains(value.count),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
            throw FeatureDataError.invalidInput
        }
        return URL(string: "https://letterboxd.com/\(value)/rss/")!
    }

    public static func parse(_ data: Data) throws -> [LetterboxdRSSItem] {
        guard data.count <= maximumBytes else { throw FeatureDataError.payloadTooLarge }
        let delegate = FeedParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), delegate.hasChannel else { throw FeatureDataError.malformedFeed }
        return delegate.items
    }

    private final class FeedParser: NSObject, XMLParserDelegate {
        private struct Pending {
            var guid: String?
            var title: String?
            var link: String?
            var published: String?
            var filmTitle: String?
            var filmYear: String?
            var rating: String?
            var watched: String?
        }
        private var pending: Pending?
        private var path: [String] = []
        private var text = ""
        private var seenIDs: Set<String> = []
        private(set) var hasChannel = false
        var items: [LetterboxdRSSItem] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String]) {
            path.append((qName ?? elementName).lowercased())
            text = ""
            if path == ["rss", "channel"] { hasChannel = true }
            if path == ["rss", "channel", "item"] { pending = Pending() }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            if let value = String(data: CDATABlock, encoding: .utf8) { text += value }
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            defer { path.removeLast(); text = "" }
            let itemPath = ["rss", "channel", "item"]
            if path == itemPath {
                if let pending { finish(pending) }
                pending = nil
                return
            }
            guard path.count == 4, path.starts(with: itemPath), let key = path.last else { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if var item = pending {
                switch key {
                case "guid": item.guid = value
                case "title": item.title = value
                case "link": item.link = value
                case "pubdate": item.published = value
                case "letterboxd:filmtitle": item.filmTitle = value
                case "letterboxd:filmyear": item.filmYear = value
                case "letterboxd:memberrating": item.rating = value
                case "letterboxd:watcheddate": item.watched = value
                default: break
                }
                pending = item
            }
        }

        private func finish(_ pending: Pending) {
            guard items.count < LetterboxdRSS.maximumItems,
                  let title = pending.title, !title.isEmpty else { return }
            let guid = pending.guid?.trimmingCharacters(in: .whitespacesAndNewlines)
            let link = pending.link.flatMap(URL.init(string:)).flatMap { url -> URL? in
                guard url.scheme?.lowercased() == "https",
                      ["letterboxd.com", "www.letterboxd.com"].contains(url.host?.lowercased() ?? ""),
                      url.user == nil, url.password == nil else { return nil }
                return url
            }
            let stableID = guid.flatMap { $0.isEmpty ? nil : $0 } ?? link?.absoluteString ?? title
            guard stableID.utf8.count <= 1_024, seenIDs.insert(stableID).inserted else { return }
            let kind: LetterboxdRSSItem.Kind
            if stableID.hasPrefix("letterboxd-watch-") { kind = .diary }
            else if stableID.hasPrefix("letterboxd-review-") { kind = .review }
            else if stableID.hasPrefix("letterboxd-list-") { kind = .list }
            else { kind = .unknown }
            let rating = pending.rating.flatMap(Double.init)
            let validRating = rating.flatMap { (0...5).contains($0) ? $0 : nil }
            items.append(LetterboxdRSSItem(
                id: stableID, kind: kind, title: String(title.prefix(500)), link: link,
                filmTitle: pending.filmTitle.map { String($0.prefix(500)) },
                filmYear: pending.filmYear.flatMap(Int.init), memberRating: validRating,
                watchedDate: pending.watched,
                publishedAt: pending.published.flatMap(Self.date)
            ))
        }

        private static func date(_ value: String) -> Date? {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
            return formatter.date(from: value)
        }
    }
}
