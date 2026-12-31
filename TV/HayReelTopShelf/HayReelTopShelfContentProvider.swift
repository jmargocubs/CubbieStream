import Foundation
import TVServices

/// Apple TV Top Shelf provider for HayReel.
/// Reads the snapshot published by the main app through the shared App Group.
@objc(HayReelTopShelfContentProvider)
final class HayReelTopShelfContentProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        let snapshot = HayReelTopShelfStore.load() ?? .previewFallback()
        let collections: [TVTopShelfItemCollection<TVTopShelfSectionedItem>] = snapshot.sections.compactMap { section in
            let items = section.items.compactMap(Self.makeItem(from:))
            guard !items.isEmpty else { return nil }
            let collection = TVTopShelfItemCollection(items: items)
            collection.title = section.title
            return collection
        }
        guard !collections.isEmpty else { return nil }
        return TVTopShelfSectionedContent(sections: collections)
    }

    private static func makeItem(from item: HayReelTopShelfSnapshot.Item) -> TVTopShelfSectionedItem? {
        guard let url = URL(string: item.deepLink) else { return nil }
        let shelfItem = TVTopShelfSectionedItem(identifier: item.id)
        if let badge = item.badge, !badge.isEmpty {
            shelfItem.title = "\(badge) · \(item.title)"
        } else {
            shelfItem.title = item.title
        }
        shelfItem.imageShape = item.imageShape == .poster ? .poster : .hdtv
        shelfItem.displayAction = TVTopShelfAction(url: url)
        return shelfItem
    }
}
