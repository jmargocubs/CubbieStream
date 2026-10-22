import Foundation

enum TrendingKind: String, Codable, Hashable {
    case movie
    case tv

    /// The library kind whose catalog may contain this title. Movies and series are never
    /// matched against each other, even when their TMDB numbers coincide.
    var libraryKind: MediaKind { self == .movie ? .movie : .series }
    var heading: String { self == .movie ? "Top 15 Trending Movies" : "Top 15 Trending TV Shows" }
}

enum TMDBSearchFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case movies = "Movies"
    case tvShows = "TV Shows"

    var id: String { rawValue }
}

enum VerifiedTMDBIdentity {
    static func resolve(title: String, year: Int?, kind: TrendingKind,
                       candidates: [TrendingTitle]) -> Int? {
        guard let year, year > 1800 else { return nil }
        let expected = normalize(title)
        guard !expected.isEmpty else { return nil }
        let matches = candidates.filter {
            $0.kind == kind && $0.year == year && normalize($0.title) == expected
        }
        return matches.count == 1 ? matches[0].tmdbID : nil
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
}

/// A title in a trending row. It is TMDB's identity and metadata only: it carries no server
/// item ID and is not a `MediaItem`, so it can never be handed to the library artwork or
/// playback paths by accident. Equality and hashing use identity (`kind` and `tmdbID`) alone,
/// so a refresh that changes the overview or artwork does not make an open selection unequal.
struct TrendingTitle: Identifiable, Hashable, Codable {
    let kind: TrendingKind
    let tmdbID: Int
    let title: String
    let year: Int?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    /// TMDB genre IDs in TMDB's order. Optional so lists cached before genres were kept still decode.
    var genreIDs: [Int]? = nil

    var id: String { "tmdb-\(kind.rawValue)-\(tmdbID)" }
    var isValid: Bool { tmdbID > 0 && !title.isEmpty }

    static func == (lhs: TrendingTitle, rhs: TrendingTitle) -> Bool {
        lhs.kind == rhs.kind && lhs.tmdbID == rhs.tmdbID
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(tmdbID)
    }
}

enum MovieRecommendationOrder {
    /// Preserve TMDB priority while dropping the current title and duplicate identities.
    static func candidates(currentTMDBID: Int, franchise: [TrendingTitle],
                           recommendations: [TrendingTitle], similar: [TrendingTitle]) -> [TrendingTitle] {
        var seen = Set<Int>()
        let franchiseTail: [TrendingTitle]
        if let current = franchise.firstIndex(where: { $0.tmdbID == currentTMDBID }) {
            franchiseTail = Array(franchise.dropFirst(current + 1))
        } else {
            franchiseTail = franchise
        }
        return (franchiseTail + recommendations + similar).filter {
            $0.kind == .movie && $0.tmdbID != currentTMDBID && seen.insert($0.tmdbID).inserted
        }
    }
}

enum RelatedTitleOrder {
    static let initialAvailabilityLimit = 16

    /// Only the initially visible cards need a related-title availability lookup.
    static func availabilityCandidates(_ titles: [TrendingTitle], limit: Int = initialAvailabilityLimit) -> [TrendingTitle] {
        Array(titles.prefix(max(0, limit)))
    }

    static func kind(for mediaKind: MediaKind) -> TrendingKind? {
        switch mediaKind {
        case .movie: .movie
        case .series: .tv
        case .episode, .live: nil
        }
    }

    /// Related rows retain TMDB's recommendation order, then broaden to similar results. Movie
    /// collections take priority and start after the current film. Identity is always exact.
    static func candidates(kind: TrendingKind, currentTMDBID: Int,
                           franchise: [TrendingTitle] = [],
                           recommendations: [TrendingTitle],
                           similar: [TrendingTitle]) -> [TrendingTitle] {
        var seen = Set<Int>()
        let collectionTail: [TrendingTitle]
        if let current = franchise.firstIndex(where: { $0.kind == .movie && $0.tmdbID == currentTMDBID }) {
            collectionTail = Array(franchise.dropFirst(current + 1))
        } else {
            collectionTail = franchise
        }
        return (collectionTail + recommendations + similar).filter {
            $0.kind == kind && $0.tmdbID > 0 && $0.tmdbID != currentTMDBID
                && seen.insert($0.tmdbID).inserted
        }
    }
}

/// What Home can open. Library rows carry a real server item; trending rows carry TMDB identity.
enum HomeSelection: Hashable {
    case library(MediaItem)
    /// A trending series confirmed on one exact server/account session.
    case confirmedSeries(MediaItem, scope: String)
    case trending(TrendingTitle)
    /// The full vertical list behind one Home ranking row. It carries only the kind; the titles
    /// come from the lists Home already loaded, so opening it never refetches.
    case ranking(TrendingKind)

    var isValid: Bool {
        switch self {
        case .library(let item), .confirmedSeries(let item, _): !item.id.isEmpty && !item.title.isEmpty
        case .trending(let title): title.isValid
        case .ranking: true
        }
    }
}

/// Opening is idempotent: while a title is already open, further taps do nothing, so a rapid
/// second tap cannot push a second details screen. Home clears `current` when the user goes back.
enum HomeNavigation {
    static func select(_ new: HomeSelection, current: HomeSelection?) -> HomeSelection? {
        if let current { return current }
        return new.isValid ? new : nil
    }

    /// Opens `new` only from the screen that offered it: Home's root (`base` empty) or a ranking
    /// list (`base == [.ranking]`). Anything already pushed above that screen means a tap is
    /// already being handled, so a second one is ignored.
    static func select(_ new: HomeSelection, on path: [HomeSelection], base: [HomeSelection]) -> HomeSelection? {
        guard path == base, base.count <= 1, base.allSatisfy(\.isRanking) else { return nil }
        if case .ranking = new, !base.isEmpty { return nil }
        return select(new, current: nil)
    }

    /// A confirmed series may be pushed above its trending details only while those details are
    /// on top and were opened directly from Home or from one ranking list.
    static func canPushConfirmedSeries(for title: TrendingTitle, on path: [HomeSelection]) -> Bool {
        guard path.last == .trending(title) else { return false }
        let base = path.dropLast()
        return base.isEmpty || (base.count == 1 && base.first?.isRanking == true)
    }

    static func confirmedSeries(for title: TrendingTitle, availability: TrendingAvailability,
                                currentScope: String) -> HomeSelection? {
        guard case .library(let item) = TrendingPresentation.resolve(
            kind: title.kind, availability: availability, currentScope: currentScope) else { return nil }
        return .confirmedSeries(item, scope: currentScope)
    }
}

extension HomeSelection {
    var isRanking: Bool { if case .ranking = self { true } else { false } }

    /// A real item on the active server, opened straight into its library detail.
    var isLibraryBacked: Bool {
        switch self {
        case .library, .confirmedSeries: true
        case .trending, .ranking: false
        }
    }
}

extension HomeNavigation {
    /// Home's root opens library titles only. TMDB titles and rankings belong to Discover, so Home
    /// never needs an availability check before opening something.
    static func selectFromHome(_ new: HomeSelection, on path: [HomeSelection]) -> HomeSelection? {
        guard new.isLibraryBacked else { return nil }
        return select(new, on: path, base: [])
    }
}

/// Opening from Discover's root (`base` empty) or one of its ranked lists. A trending series
/// already confirmed on the current session opens its library screen directly; everything else
/// opens TMDB details, which check availability themselves once on screen.
enum DiscoverNavigation {
    static func select(_ new: HomeSelection, on path: [HomeSelection], base: [HomeSelection],
                       known: TrendingAvailability?, currentScope: String) -> HomeSelection? {
        var destination = new
        if case .trending(let title) = new, let known,
           let library = HomeNavigation.confirmedSeries(for: title, availability: known,
                                                        currentScope: currentScope) {
            destination = library
        }
        return HomeNavigation.select(destination, on: path, base: base)
    }
}

/// Where a trending title stands against the active server's library.
enum TrendingAvailability: Equatable {
    case pending
    /// Confirmed by exact TMDB ID. `scope` is the session the match was made on; playback and
    /// navigation must still be on that scope or the match is void.
    case available(ConfirmedLibraryTitle)
    case unavailable
    /// More than one library item carries this TMDB ID, so no single title can be confirmed.
    case ambiguous
    /// The library could not be read (or only partly), so absence cannot be claimed.
    case failed
}

struct ConfirmedLibraryTitle: Equatable {
    let item: MediaItem
    let scope: String
}

enum MovieRecommendationFailure: String {
    case noCandidates
    case libraryUnavailable
    case incompleteLibraryIndex
    case noExactAvailableMatch
    case sessionChanged
}

enum MovieRecommendationResolution {
    case available(tmdbID: Int, title: ConfirmedLibraryTitle)
    case unavailable(MovieRecommendationFailure)
}

/// What a trending details screen shows for the availability it currently holds.
enum TrendingPresentation: Equatable {
    /// TMDB details, with the library status and (for a movie) Play.
    case trending
    /// A confirmed series: the existing series/episode screen for that library item, in place.
    case library(MediaItem)

    /// A series with an exact-ID match confirmed on the session still in use goes straight to the
    /// existing series screen. Everything else, including movies and a match from another session,
    /// stays on TMDB details, so nothing can be opened or played on the wrong server.
    static func resolve(kind: TrendingKind, availability: TrendingAvailability, currentScope: String) -> TrendingPresentation {
        guard kind == .tv, case .available(let confirmed) = availability,
              confirmed.scope == currentScope, confirmed.item.kind == .series else { return .trending }
        return .library(confirmed.item)
    }

    /// The "checking" state is for a title with no settled answer on this session. A title already
    /// answered (matched or not in the library) keeps showing that answer while a recheck runs,
    /// so reopening it never flashes back to "Checking your library…".
    static func needsPendingReset(current: TrendingAvailability, answeredScope: String?, currentScope: String) -> Bool {
        switch current {
        case .available, .unavailable: return answeredScope != currentScope
        case .pending, .ambiguous, .failed: return true
        }
    }

    /// An already-confirmed series is not demoted by a recheck that only failed or was interrupted
    /// (a library refresh, a dropped request): a viewer in the middle of the episode list keeps it.
    /// A definite answer (not found, ambiguous, or a new match) or a changed session replaces it.
    static func settle(current: TrendingAvailability, result: TrendingAvailability, currentScope: String) -> TrendingAvailability {
        if case .available(let held) = current, held.scope == currentScope, result == .failed || result == .pending {
            return current
        }
        return result
    }
}

/// Pure outcome of looking one TMDB ID up in one kind's catalog index. Titles and years are
/// never compared: a remake cannot match an original, and a missing ID matches nothing.
enum TrendingMatch: Equatable {
    case match(itemID: String)
    case ambiguous
    case notFound
    /// Nothing matched, but the catalog was only partly read, so absence is unproven.
    case unconfirmed

    static func resolve(tmdbID: Int, in index: LibraryProviderIndex, complete: Bool) -> TrendingMatch {
        guard tmdbID > 0 else { return .notFound }
        let ids = index.tmdbItemIDs(tmdbID)
        switch ids.count {
        case 0: return complete ? .notFound : .unconfirmed
        case 1: return complete ? .match(itemID: ids[0]) : .unconfirmed
        default: return .ambiguous
        }
    }
}

/// Availability and catalog-index caches, both keyed by session scope and media kind.
struct TrendingAvailabilityCache {
    static let indexLifetime: TimeInterval = 60 * 60
    static let partialIndexLifetime: TimeInterval = 20
    static let foundLifetime: TimeInterval = 60 * 60
    static let missingLifetime: TimeInterval = 5 * 60

    struct Entry { let value: TrendingAvailability; let at: Date }
    struct IndexEntry { let index: LibraryProviderIndex; let complete: Bool; let at: Date }

    private var answers: [String: Entry] = [:]
    private var indexes: [String: IndexEntry] = [:]

    private static func answerKey(scope: String, title: TrendingTitle) -> String { "\(scope)|\(title.id)" }
    private static func indexKey(scope: String, kind: TrendingKind) -> String { "\(scope)|\(kind.rawValue)" }

    func answer(scope: String, title: TrendingTitle, now: Date = Date()) -> TrendingAvailability? {
        guard let entry = answers[Self.answerKey(scope: scope, title: title)] else { return nil }
        let lifetime = entry.value == .unavailable ? Self.missingLifetime : Self.foundLifetime
        let age = now.timeIntervalSince(entry.at)
        return age >= 0 && age < lifetime ? entry.value : nil
    }

    /// Only settled answers are kept. Pending, ambiguous, and failed results are always re-asked.
    mutating func store(_ value: TrendingAvailability, scope: String, title: TrendingTitle, now: Date = Date()) {
        switch value {
        case .available, .unavailable: answers[Self.answerKey(scope: scope, title: title)] = Entry(value: value, at: now)
        case .pending, .ambiguous, .failed: break
        }
    }

    func index(scope: String, kind: TrendingKind, now: Date = Date()) -> (index: LibraryProviderIndex, complete: Bool)? {
        guard let entry = indexes[Self.indexKey(scope: scope, kind: kind)] else { return nil }
        let age = now.timeIntervalSince(entry.at)
        let lifetime = entry.complete ? Self.indexLifetime : Self.partialIndexLifetime
        return age >= 0 && age < lifetime ? (entry.index, entry.complete) : nil
    }

    mutating func store(index: LibraryProviderIndex, complete: Bool, scope: String, kind: TrendingKind,
                        now: Date = Date()) {
        indexes[Self.indexKey(scope: scope, kind: kind)] = IndexEntry(index: index, complete: complete, at: now)
    }

    mutating func removeAll() {
        answers.removeAll()
        indexes.removeAll()
    }
}

enum TMDBArtworkIdentityPolicy {
    /// Artwork may use an exact identity already present in a cached index, but must not cause
    /// discovery or guess from a title. Multiple provider IDs for one item remain ambiguous.
    static func cachedID(itemID: String, in index: LibraryProviderIndex) -> Int? {
        let ids = index.tmdbIDs(itemID: itemID)
        return ids.count == 1 ? ids[0] : nil
    }
}
