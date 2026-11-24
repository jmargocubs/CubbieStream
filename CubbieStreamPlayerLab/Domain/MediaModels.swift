import Foundation

enum MediaSegmentKind: String, Codable, CaseIterable, Sendable {
    case intro, recap, credits, preview
}

struct MediaSegment: Codable, Equatable, Sendable, Identifiable {
    let kind: MediaSegmentKind
    let startSeconds: TimeInterval
    let endSeconds: TimeInterval
    var id: String { "\(kind.rawValue):\(startSeconds):\(endSeconds)" }

    func validated(duration: TimeInterval, tolerance: TimeInterval = 2) -> MediaSegment? {
        guard startSeconds.isFinite, endSeconds.isFinite, duration.isFinite,
              startSeconds >= 0, endSeconds > startSeconds, duration > 0,
              startSeconds < duration, endSeconds <= duration + tolerance else { return nil }
        return MediaSegment(kind: kind, startSeconds: min(startSeconds, duration), endSeconds: min(endSeconds, duration))
    }
}

/// One provider marker request. `failure` distinguishes "the server has no markers for this item"
/// (an empty, successful answer) from a request that could not be completed.
struct MediaSegmentLoad: Equatable, Sendable {
    var segments: [MediaSegment] = []
    var failure: String? = nil

    static func reason(for error: Error) -> String {
        if error is CancellationError { return "Cancelled" }
        if let urlError = error as? URLError { return urlError.code == .cancelled ? "Cancelled" : "Network error" }
        return (error as? LocalizedError)?.errorDescription ?? "Request failed"
    }
}

enum MediaKind: String, CaseIterable, Identifiable {
    case movie = "Movies"
    case series = "TV Shows"
    case episode = "Episodes"
    case live = "Live TV"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .movie: "film"
        case .series, .episode: "tv"
        case .live: "dot.radiowaves.left.and.right"
        }
    }
}

struct MediaItem: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let kind: MediaKind
    let imageURL: URL?
    let backdropURL: URL?
    /// Landscape-oriented thumb (~16:9) used when a backdrop is missing, so
    /// widescreen rows never stretch a portrait poster.
    let thumbURL: URL?
    let logoURL: URL?
    let accent: String
    let overview: String?
    let year: Int?
    let genres: [String]
    let runtimeMinutes: Int?
    let dateCreated: String?
    let rating: Double?
    let isPlayed: Bool
    let isFavorite: Bool
    let resumePositionTicks: Int64
    let seriesName: String?
    let seriesID: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let unplayedItemCount: Int?
    let cast: [MediaCastMember]
    let tmdbID: Int?
    /// TVDB and IMDb provider IDs as reported by the media server. On an episode
    /// these are the episode's IDs; the parent series is looked up separately.
    let tvdbID: Int?
    let imdbID: String?
    var movieMetadata: MovieProviderMetadata? = nil

    init(id: String, title: String, subtitle: String, kind: MediaKind, imageURL: URL?, backdropURL: URL? = nil, thumbURL: URL? = nil, logoURL: URL? = nil, accent: String, overview: String? = nil, year: Int? = nil, genres: [String] = [], runtimeMinutes: Int? = nil, dateCreated: String? = nil, rating: Double? = nil, isPlayed: Bool = false, isFavorite: Bool = false, resumePositionTicks: Int64 = 0, seriesName: String? = nil, seriesID: String? = nil, seasonNumber: Int? = nil, episodeNumber: Int? = nil, unplayedItemCount: Int? = nil, cast: [MediaCastMember] = [], tmdbID: Int? = nil, tvdbID: Int? = nil, imdbID: String? = nil) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.kind = kind; self.imageURL = imageURL; self.backdropURL = backdropURL; self.thumbURL = thumbURL; self.logoURL = logoURL; self.accent = accent; self.overview = overview; self.year = year; self.genres = genres; self.runtimeMinutes = runtimeMinutes
        self.dateCreated = dateCreated; self.rating = rating; self.isPlayed = isPlayed; self.isFavorite = isFavorite; self.resumePositionTicks = resumePositionTicks; self.seriesName = seriesName; self.seriesID = seriesID; self.seasonNumber = seasonNumber; self.episodeNumber = episodeNumber;         self.unplayedItemCount = unplayedItemCount; self.cast = cast; self.tmdbID = tmdbID
        self.tvdbID = tvdbID; self.imdbID = imdbID
    }
}

/// Optional facts from a provider's catalog record, not inferred from titles or probed streams.
struct MovieProviderMetadata: Hashable {
    var studios: [String]? = nil
    var criticRating: Double? = nil
    var width: Int? = nil
    var height: Int? = nil
    var videoRange: String? = nil
    var audioCodec: String? = nil
    var audioChannels: Int? = nil

    static func videoRangeLabel(_ raw: String?) -> String? {
        switch raw?.uppercased() {
        case "DOVI", "DOVIWITHHDR10", "DOVIWITHHDR10PLUS", "DOVIWITHHLG", "DOVIWITHSDR", "DOVIENHANCEMENTLAYER":
            "Dolby Vision"
        case "HDR10PLUS": "HDR10+"
        case "HDR10": "HDR10"
        case "HDR": "HDR"
        case "HLG": "HLG"
        case "SDR": "SDR"
        default: nil
        }
    }
}

struct MediaCastMember: Hashable, Identifiable {
    let id: String
    let name: String
    let role: String?
    let imageURL: URL?
}

/// A provider collection (for example a Jellyfin/Silo "BoxSet" franchise). Kept separate from
/// `MediaItem` so collections never enter title lists, playback or kind switches.
struct MediaCollection: Identifiable, Hashable {
    let id: String
    let title: String
    let imageURL: URL?
    let backdropURL: URL?
    let overview: String?

    init(id: String, title: String, imageURL: URL?, backdropURL: URL? = nil, overview: String? = nil) {
        self.id = id; self.title = title; self.imageURL = imageURL
        self.backdropURL = backdropURL; self.overview = overview
    }
}

extension MediaItem {
    /// The same item with no saved resume position, for "Start Over". Every other field is kept,
    /// so playback still routes through the same source, coordinator and progress reporting.
    func startingOver() -> MediaItem {
        MediaItem(id: id, title: title, subtitle: subtitle, kind: kind, imageURL: imageURL,
                  backdropURL: backdropURL, thumbURL: thumbURL, logoURL: logoURL, accent: accent,
                  overview: overview, year: year, genres: genres, runtimeMinutes: runtimeMinutes,
                  dateCreated: dateCreated, rating: rating, isPlayed: isPlayed, isFavorite: isFavorite,
                  resumePositionTicks: 0, seriesName: seriesName, seriesID: seriesID,
                  seasonNumber: seasonNumber, episodeNumber: episodeNumber,
                  unplayedItemCount: unplayedItemCount, cast: cast, tmdbID: tmdbID, tvdbID: tvdbID,
                  imdbID: imdbID)
    }
}

struct MediaLibrary: Identifiable, Hashable {
    let id: String
    let name: String
    let collectionType: String?
    let itemCount: Int?
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case title = "Title"
    case dateAdded = "Date added"
    case releaseDate = "Release date"
    case rating = "Rating"
    var id: String { rawValue }
}

enum LibraryWatchFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case unwatched = "Unwatched"
    case watched = "Watched"
    var id: String { rawValue }
}

enum DiscoveryKind: String, CaseIterable, Identifiable {
    case continueWatching = "Continue Watching"
    case nextUp = "Next Episode"
    case recentMovies = "Recently Added Movies"
    case recentEpisodes = "Recently Added Episodes"
    case favorites = "Favorites"
    case unwatched = "Unwatched"
    var id: String { rawValue }
}

struct DiscoveryRow: Identifiable {
    let kind: DiscoveryKind
    var items: [MediaItem]
    var hasMore: Bool
    var nextStartIndex: Int
    var isLoadingMore = false
    var id: DiscoveryKind { kind }
}

struct MediaSearchPage {
    let items: [MediaItem]
    let totalCount: Int
}

public struct PlaybackTrackItem: Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let language: String?
    public let codec: String
    public let channels: Int
    public let isDefault: Bool
    public let isForced: Bool
    public let isHearingImpaired: Bool
    public let isAtmos: Bool
    public let isDTSX: Bool
    public let isExternal: Bool

    public init(id: Int, name: String, language: String? = nil, codec: String = "", channels: Int = 0, isDefault: Bool = false, isForced: Bool = false, isHearingImpaired: Bool = false, isAtmos: Bool = false, isDTSX: Bool = false, isExternal: Bool = false) {
        self.id = id; self.name = name; self.language = language; self.codec = codec; self.channels = channels
        self.isDefault = isDefault; self.isForced = isForced; self.isHearingImpaired = isHearingImpaired
        self.isAtmos = isAtmos; self.isDTSX = isDTSX; self.isExternal = isExternal
    }

    public var displayTitle: String {
        if !name.isEmpty && name != "und" {
            return name
        }
        if let language, !language.isEmpty && language != "und" {
            return language.uppercased()
        }
        return "Track \(id)"
    }

    public var details: String {
        var badges: [String] = []
        if isAtmos { badges.append("Dolby Atmos") }
        else if isDTSX { badges.append("DTS:X") }
        else if channels > 0 {
            badges.append(channels == 8 ? "7.1" : (channels == 6 ? "5.1" : (channels == 2 ? "Stereo" : "\(channels)ch")))
        }
        if !codec.isEmpty { badges.append(codec.uppercased()) }
        if isHearingImpaired { badges.append("SDH") }
        if isForced { badges.append("Forced") }
        return badges.joined(separator: " · ")
    }
}
