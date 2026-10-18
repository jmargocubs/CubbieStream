import Foundation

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
    let playSessionID: String?
    enum CodingKeys: String, CodingKey {
        case mediaSources = "MediaSources", errorCode = "ErrorCode", playSessionID = "PlaySessionId"
    }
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
