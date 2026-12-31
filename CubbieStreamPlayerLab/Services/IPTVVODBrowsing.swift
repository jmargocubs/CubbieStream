import Foundation
import Observation

/// Provider-scoped presentation state for the existing disk-backed Xtream catalog. This is a
/// bridge to the shared MediaItem/MediaServerPage/PlaybackSource contracts, not another catalog.
enum IPTVVODCatalogState: Equatable {
    case notImported
    case importing
    case ready
    case partial(String)
    case failed(String)
}

enum IPTVVODBrowsingError: LocalizedError {
    case importFailed(String)
    var errorDescription: String? {
        switch self { case .importFailed(let message): message }
    }
}

@MainActor
@Observable
final class IPTVVODBrowsing: LibraryBrowseDataSource {
    private let service: IPTVService
    private(set) var providerID: UUID?
    private(set) var kind: IPTVVODKind = .movie
    private(set) var categoryID: String?
    private(set) var query = ""
    private(set) var categories: [IPTVCategory] = []
    private(set) var items: [MediaItem] = []
    private(set) var totalCount = 0
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var detail: MediaItem?
    private(set) var episodes: [MediaItem] = []
    private(set) var detailError: String?
    private var generation = 0
    private var browseQueryKey: String?
    private let pageSize = 60

    init(service: IPTVService) { self.service = service }

    var catalogState: IPTVVODCatalogState {
        guard let providerID else { return .notImported }
        return service.vodCatalogState(providerID: providerID, kind: kind)
    }

    func browseCapabilities(for kind: MediaKind) -> LibraryBrowseCapabilities {
        guard kind == self.kind.mediaKind else { return .titleOrderOnly(categories: false) }
        return .titleOrderOnly(categories: !categories.isEmpty)
    }

    /// Changing provider, VOD kind, category, or search reloads page one; paging alone leaves
    /// this identity stable so the shared browse screen never restarts after a page load.
    var browseIdentity: String {
        "\(providerID?.uuidString ?? "none")|\(kind.rawValue)|\(categoryID ?? "")|\(query)"
    }

    var hasMore: Bool { items.count < totalCount }

    func loadedItems(for kind: MediaKind) -> [MediaItem] { kind == self.kind.mediaKind ? items : [] }
    func totalCount(for kind: MediaKind) -> Int { kind == self.kind.mediaKind ? totalCount : 0 }
    func isLoadingMore(for kind: MediaKind) -> Bool { kind == self.kind.mediaKind && isLoading }
    func availableGenres(for kind: MediaKind) -> [String] {
        kind == self.kind.mediaKind ? categories.map(\.name) : []
    }

    /// `LibraryBrowseScreen` uses the same query seam as Jellyfin/server catalogs. Xtream has category
    /// filtering but no watched state or server-side sort; unsupported choices are not faked.
    func loadPage(_ browseQuery: LibraryBrowseQuery, reset: Bool) async {
        guard browseQuery.kind == kind.mediaKind else { return }
        let category = browseQuery.genre.flatMap { name in categories.first { $0.name == name }?.id }
        if browseQuery.genre != nil && category == nil {
            generation &+= 1; isLoading = false
            errorMessage = "This category is not available for the selected IPTV provider."
            if reset { items = []; totalCount = 0 }
            return
        }
        guard browseQuery.watchFilter == .all, browseQuery.sort == .title else {
            generation &+= 1; isLoading = false
            errorMessage = "This Xtream catalog cannot sort or filter by watch status."
            if reset { items = []; totalCount = 0 }
            return
        }
        if reset || browseQueryKey != browseQuery.key || categoryID != category {
            browseQueryKey = browseQuery.key
            generation &+= 1
            let request = generation
            categoryID = category
            items = []; totalCount = 0
            await loadPage(startIndex: 0, generation: request)
        } else {
            await loadMore()
        }
    }

    /// Switching accounts, kinds, category, or search discards the old page immediately. A late
    /// answer from a previous selection cannot repopulate another provider's screen.
    func select(providerID: UUID?, kind: IPTVVODKind, categoryID: String? = nil, query: String = "") async {
        generation &+= 1
        let request = generation
        self.providerID = providerID
        self.kind = kind
        self.categoryID = categoryID
        self.query = query
        browseQueryKey = nil
        items = []; totalCount = 0; detail = nil; episodes = []
        errorMessage = nil; detailError = nil
        categories = providerID.map { service.vodCategories(providerID: $0, kind: kind) } ?? []
        guard providerID != nil else { isLoading = false; return }
        await loadPage(startIndex: 0, generation: request)
    }

    func loadMore() async {
        guard !isLoading, hasMore else { return }
        await loadPage(startIndex: items.count, generation: generation)
    }

    func refresh() async {
        guard let providerID else { return }
        generation &+= 1
        let request = generation
        isLoading = true; errorMessage = nil
        do {
            try await service.refreshVODCatalog(providerID: providerID, kind: kind)
            guard request == generation else { return }
            categories = service.vodCategories(providerID: providerID, kind: kind)
            items = []; totalCount = 0
            await loadPage(startIndex: 0, generation: request)
        } catch {
            guard request == generation else { return }
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    func openDetail(_ item: MediaItem) async {
        generation &+= 1
        let request = generation
        isLoading = false
        detail = nil; episodes = []; detailError = nil
        guard let providerID, let id = IPTVVODItemID.parse(item.id), id.providerID == providerID else {
            detailError = "This title belongs to another provider."
            return
        }
        do {
            let selected = id.part == .movie ? await service.movieMetadata(itemID: item.id) : await service.vodItem(id: item.id)
            guard let fresh = selected else {
                throw IPTVError.invalidSource
            }
            guard request == generation else { return }
            detail = fresh
            if id.part == .series {
                let loaded = try await service.seriesEpisodes(itemID: item.id)
                guard request == generation else { return }
                episodes = loaded
            }
        } catch {
            guard request == generation else { return }
            detailError = error.localizedDescription
        }
    }

    /// The caller sends this source and its MediaItem to the one PlaybackCoordinator session.
    func playbackSource(for item: MediaItem) async throws -> PlaybackSource {
        guard let providerID, let id = IPTVVODItemID.parse(item.id), id.providerID == providerID,
              id.part != .series else { throw IPTVError.invalidSource }
        return try await service.vodPlaybackSource(itemID: item.id)
    }

    private func loadPage(startIndex: Int, generation request: Int) async {
        guard let providerID else { return }
        isLoading = true; errorMessage = nil
        do {
            let page = try await service.vodPage(providerID: providerID, kind: kind,
                                                 startIndex: startIndex, limit: pageSize,
                                                 query: query, categoryID: categoryID)
            guard request == generation else { return }
            if startIndex == 0 { items = page.items } else { items.append(contentsOf: page.items) }
            totalCount = page.totalCount
            isLoading = false
        } catch {
            guard request == generation else { return }
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }
}
