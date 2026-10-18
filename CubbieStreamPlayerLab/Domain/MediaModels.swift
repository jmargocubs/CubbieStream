import Foundation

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

    init(id: String, title: String, subtitle: String, kind: MediaKind, imageURL: URL?, backdropURL: URL? = nil, thumbURL: URL? = nil, logoURL: URL? = nil, accent: String, overview: String? = nil, year: Int? = nil, genres: [String] = [], runtimeMinutes: Int? = nil, dateCreated: String? = nil, rating: Double? = nil, isPlayed: Bool = false, isFavorite: Bool = false, resumePositionTicks: Int64 = 0, seriesName: String? = nil, seriesID: String? = nil, seasonNumber: Int? = nil, episodeNumber: Int? = nil, unplayedItemCount: Int? = nil, cast: [MediaCastMember] = []) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.kind = kind; self.imageURL = imageURL; self.backdropURL = backdropURL; self.thumbURL = thumbURL; self.logoURL = logoURL; self.accent = accent; self.overview = overview; self.year = year; self.genres = genres; self.runtimeMinutes = runtimeMinutes
        self.dateCreated = dateCreated; self.rating = rating; self.isPlayed = isPlayed; self.isFavorite = isFavorite; self.resumePositionTicks = resumePositionTicks; self.seriesName = seriesName; self.seriesID = seriesID; self.seasonNumber = seasonNumber; self.episodeNumber = episodeNumber; self.unplayedItemCount = unplayedItemCount; self.cast = cast
    }
}

struct MediaCastMember: Hashable, Identifiable {
    let id: String
    let name: String
    let role: String?
    let imageURL: URL?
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
    var serverKey: String {
        switch self {
        case .title: "SortName"
        case .dateAdded: "DateCreated"
        case .releaseDate: "PremiereDate"
        case .rating: "CommunityRating"
        }
    }
    var serverOrder: String { self == .title ? "Ascending" : "Descending" }
}

enum LibraryWatchFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case unwatched = "Unwatched"
    case watched = "Watched"
    var id: String { rawValue }
    var isPlayed: Bool? {
        switch self {
        case .all: nil
        case .unwatched: false
        case .watched: true
        }
    }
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

struct JellyfinServerInfo: Codable, Equatable {
    let serverName: String?
    let version: String?
    let id: String?

    enum CodingKeys: String, CodingKey {
        case serverName = "ServerName"
        case version = "Version"
        case id = "Id"
    }
}

struct JellyfinUser: Codable, Equatable {
    let id: String
    let name: String

    enum CodingKeys: String, CodingKey { case id = "Id", name = "Name" }
}

struct JellyfinAuthResponse: Codable, Equatable {
    let accessToken: String
    let user: JellyfinUser

    enum CodingKeys: String, CodingKey {
        case accessToken = "AccessToken"
        case user = "User"
    }
}

struct JellyfinItem: Codable, Identifiable {
    let id: String
    let name: String
    let type: String
    let overview: String?
    let imageTags: [String: String]?
    let backdropImageTags: [String]?
    let premiereDate: String?
    let genres: [String]?
    let runTimeTicks: Int64?
    let collectionType: String?
    let indexNumber: Int?
    let parentIndexNumber: Int?
    let dateCreated: String?
    let communityRating: Double?
    let seriesName: String?
    let seriesID: String?
    let userData: JellyfinUserData?
    let people: [JellyfinPerson]?
    /// External IDs (Imdb, Tmdb, Tvdb) when the request asks for the ProviderIds field.
    var providerIds: [String: String]? = nil

    enum CodingKeys: String, CodingKey {
        case id = "Id", name = "Name", type = "Type", overview = "Overview", imageTags = "ImageTags", backdropImageTags = "BackdropImageTags", premiereDate = "PremiereDate", genres = "Genres", runTimeTicks = "RunTimeTicks", collectionType = "CollectionType", indexNumber = "IndexNumber", parentIndexNumber = "ParentIndexNumber", dateCreated = "DateCreated", communityRating = "CommunityRating", seriesName = "SeriesName", seriesID = "SeriesId", userData = "UserData", people = "People", providerIds = "ProviderIds"
    }
}

struct JellyfinPerson: Codable {
    let name: String
    let role: String?
    let type: String?
    let primaryImageTag: String?
    let id: String?

    enum CodingKeys: String, CodingKey {
        case name = "Name", role = "Role", type = "Type", primaryImageTag = "PrimaryImageTag", id = "Id"
    }
}

struct JellyfinUserData: Codable {
    let played: Bool?
    let isFavorite: Bool?
    let playbackPositionTicks: Int64?
    let unplayedItemCount: Int?
    enum CodingKeys: String, CodingKey {
        case played = "Played", isFavorite = "IsFavorite", playbackPositionTicks = "PlaybackPositionTicks", unplayedItemCount = "UnplayedItemCount"
    }
}

struct JellyfinPlaybackInfo: Decodable {
    let mediaSources: [JellyfinMediaSource]
    let errorCode: String?
    enum CodingKeys: String, CodingKey { case mediaSources = "MediaSources", errorCode = "ErrorCode" }
}

struct JellyfinMediaSource: Decodable, Identifiable {
    let id: String
    let container: String?
    let supportsDirectPlay: Bool
    let supportsDirectStream: Bool
    let supportsTranscoding: Bool
    let directStreamUrl: String?
    let transcodingUrl: String?
    let mediaStreams: [JellyfinMediaStream]?
    enum CodingKeys: String, CodingKey {
        case id = "Id", container = "Container", supportsDirectPlay = "SupportsDirectPlay", supportsDirectStream = "SupportsDirectStream", supportsTranscoding = "SupportsTranscoding", directStreamUrl = "DirectStreamUrl", transcodingUrl = "TranscodingUrl", mediaStreams = "MediaStreams"
    }
}

struct JellyfinMediaStream: Decodable {
    let type: String
    let codec: String?
    let width: Int?
    let height: Int?
    enum CodingKeys: String, CodingKey { case type = "Type", codec = "Codec", width = "Width", height = "Height" }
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
