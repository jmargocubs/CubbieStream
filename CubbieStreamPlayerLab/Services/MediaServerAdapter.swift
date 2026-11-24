import Foundation

/// The credential is opaque to LibraryService and remains in Keychain through
/// ConnectionStore. Only the active adapter interprets its stored format.
struct MediaServerSession {
    let serverURL: URL
    let userID: String
    let userName: String
    let credential: String
}

struct MediaServerUser: Equatable {
    let id: String
    let name: String
}

struct MediaServerInfo {
    let serverName: String?
    let version: String?
    let id: String?
}

struct MediaServerPage {
    let items: [MediaItem]
    let totalCount: Int
}

struct MediaServerCollectionPage {
    var sourceCount: Int? = nil
    let items: [MediaCollection]
    /// nil only for providers without a reported count.
    let totalCount: Int?
}

struct MediaServerProviderIDRecord {
    let itemID: String
    let ids: [String: String]?
}

struct MediaServerProviderIDPage {
    let items: [MediaServerProviderIDRecord]
    let totalCount: Int
}

/// These are operations the current Silo integration actually implements.
enum MediaServerOperation: Hashable {
    case passwordAuthentication, savedSession, libraries, pagination, metadata
    case artwork, playbackSources, playbackProgressReporting, favorites, resumePositions, nextUp, providerIDs, mediaSegments
}

enum MediaServerError: LocalizedError {
    case unauthorized
    case unsupportedOperation

    var errorDescription: String? {
        switch self {
        case .unauthorized: "Authentication was rejected by the server."
        case .unsupportedOperation: "This server does not support that operation."
        }
    }
}

/// LibraryService owns presentation state, caching, and request scheduling.
/// An adapter owns server protocol details and returns Kyro's existing models.
protocol MediaSegmentProvider: Sendable {
    func mediaSegments(session: MediaServerSession, itemID: String) async throws -> [MediaSegment]
}

protocol MediaServerAdapter: MediaSegmentProvider, Sendable {
    var provider: MediaServerProvider { get }
    var operations: Set<MediaServerOperation> { get }

    func authenticate(serverURL: URL, username: String, password: String) async throws -> MediaServerSession
    func restoreSession(from storedCredential: String) -> MediaServerSession?
    func storedCredential(for session: MediaServerSession) throws -> String
    func isAuthenticationFailure(_ error: Error) -> Bool

    func serverInfo(session: MediaServerSession) async throws -> MediaServerInfo
    func libraries(session: MediaServerSession) async throws -> [MediaLibrary]
    func libraryPage(session: MediaServerSession, kind: MediaKind, startIndex: Int,
                     sort: LibrarySort, genre: String?, watchFilter: LibraryWatchFilter) async throws -> MediaServerPage
    func discoveryPage(session: MediaServerSession, kind: DiscoveryKind,
                       startIndex: Int) async throws -> MediaServerPage
    func search(session: MediaServerSession, query: String, startIndex: Int) async throws -> MediaServerPage
    func genres(session: MediaServerSession) async throws -> [String]
    func nextUpPage(session: MediaServerSession, seriesID: String?, limit: Int) async throws -> MediaServerPage
    func seasons(session: MediaServerSession, seriesID: String) async throws -> [MediaItem]
    func episodes(session: MediaServerSession, seriesID: String, seasonID: String) async throws -> [MediaItem]
    func televisionEpisodes(session: MediaServerSession, seriesID: String, seasonID: String) async throws -> [MediaItem]
    func item(session: MediaServerSession, id: String) async throws -> MediaItem
    func providerIDPage(session: MediaServerSession, kind: MediaKind,
                        startIndex: Int, limit: Int) async throws -> MediaServerProviderIDPage
    func exactProviderIDPage(session: MediaServerSession, kind: MediaKind,
                             tmdbID: Int) async throws -> MediaServerProviderIDPage
    func candidateProviderIDPage(session: MediaServerSession, kind: MediaKind,
                                 searchTerm: String, limit: Int) async throws -> MediaServerPage
    func artworkData(session: MediaServerSession, at url: URL) async throws -> Data
    func playbackSource(session: MediaServerSession, itemID: String) async throws -> PlaybackSource

    /// Whether `collections` / `collectionItems` are served. Optional; defaults to false.
    var supportsCollections: Bool { get }
    /// One page of the provider's collections. Optional; throws `unsupportedOperation` by default.
    func collections(session: MediaServerSession, startIndex: Int) async throws -> [MediaCollection]
    func collectionPage(session: MediaServerSession, startIndex: Int) async throws -> MediaServerCollectionPage
    /// The movies and series inside one collection. Optional.
    func collectionItems(session: MediaServerSession, collectionID: String) async throws -> [MediaItem]
    func collectionHasItems(session: MediaServerSession, collectionID: String, kind: MediaKind) async throws -> Bool
    func movieCollectionItemIDs(session: MediaServerSession, collectionID: String) async throws -> Set<String>
    func seriesCollectionItemIDs(session: MediaServerSession, collectionID: String) async throws -> Set<String>
    func movieCatalogPage(session: MediaServerSession, startIndex: Int) async throws -> MediaServerPage
    func movieDetails(session: MediaServerSession, id: String) async throws -> MediaItem
}

extension MediaSegmentProvider {
    func mediaSegments(session: MediaServerSession, itemID: String) async throws -> [MediaSegment] { [] }
}

extension MediaServerAdapter {
    func collectionHasItems(session: MediaServerSession, collectionID: String, kind: MediaKind) async throws -> Bool {
        throw MediaServerError.unsupportedOperation
    }
    func collectionPage(session: MediaServerSession, startIndex: Int) async throws -> MediaServerCollectionPage {
        MediaServerCollectionPage(items: try await collections(session: session, startIndex: startIndex), totalCount: nil)
    }
    func televisionEpisodes(session: MediaServerSession, seriesID: String, seasonID: String) async throws -> [MediaItem] {
        try await episodes(session: session, seriesID: seriesID, seasonID: seasonID)
    }
    func movieCatalogPage(session: MediaServerSession, startIndex: Int) async throws -> MediaServerPage {
        try await libraryPage(session: session, kind: .movie, startIndex: startIndex,
                              sort: .title, genre: nil, watchFilter: .all)
    }

    func movieCollectionItemIDs(session: MediaServerSession, collectionID: String) async throws -> Set<String> {
        Set(try await collectionItems(session: session, collectionID: collectionID).filter { $0.kind == .movie }.map(\.id))
    }
    func seriesCollectionItemIDs(session: MediaServerSession, collectionID: String) async throws -> Set<String> {
        Set(try await collectionItems(session: session, collectionID: collectionID).filter { $0.kind == .series }.map(\.id))
    }
    func movieDetails(session: MediaServerSession, id: String) async throws -> MediaItem {
        try await item(session: session, id: id)
    }
    var supportsCollections: Bool { false }
    func collections(session: MediaServerSession, startIndex: Int) async throws -> [MediaCollection] {
        throw MediaServerError.unsupportedOperation
    }
    func collectionItems(session: MediaServerSession, collectionID: String) async throws -> [MediaItem] {
        throw MediaServerError.unsupportedOperation
    }

    func exactProviderIDPage(session: MediaServerSession, kind: MediaKind,
                             tmdbID: Int) async throws -> MediaServerProviderIDPage {
        throw MediaServerError.unsupportedOperation
    }
    func candidateProviderIDPage(session: MediaServerSession, kind: MediaKind,
                                 searchTerm: String, limit: Int) async throws -> MediaServerPage {
        throw MediaServerError.unsupportedOperation
    }
}
