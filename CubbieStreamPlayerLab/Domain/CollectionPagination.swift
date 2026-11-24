import Foundation

/// Reads complete provider collection pages. An empty/overlapping page before a
/// reported total is reached is an error, not evidence of an empty collection.
enum CollectionPagination {
    struct Page<Item> {
        let items: [Item]
        let total: Int?
    }

    static func all<Item, ID: Hashable>(pageSize: Int = 100,
                                       id: (Item) -> ID,
                                       fetch: (Int, Int) async throws -> Page<Item>) async throws -> [Item] {
        var result: [Item] = []
        var seen = Set<ID>()
        var offset = 0
        while true {
            try Task.checkCancellation()
            let page = try await fetch(offset, pageSize)
            guard page.items.allSatisfy({ seen.insert(id($0)).inserted }) else {
                throw CollectionPageError.incomplete
            }
            result += page.items
            offset += page.items.count
            if let total = page.total {
                if offset >= total { return result }
                guard !page.items.isEmpty else { throw CollectionPageError.incomplete }
            } else if page.items.count < pageSize {
                return result
            }
            // Defend against a provider ignoring StartIndex rather than spinning forever.
            guard offset <= 100_000 else { throw CollectionPageError.incomplete }
        }
    }
}

enum CollectionPageError: Error { case incomplete }
