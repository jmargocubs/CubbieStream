import Foundation

struct JellyfinMediaSegmentsResponse: Decodable {
    let items: [JellyfinMediaSegmentDTO]
    enum CodingKeys: String, CodingKey { case items = "Items" }

    /// One malformed marker must not discard the item's other markers.
    private struct Lossy: Decodable {
        let value: JellyfinMediaSegmentDTO?
        init(from decoder: Decoder) throws { value = try? JellyfinMediaSegmentDTO(from: decoder) }
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        items = (try values.decodeIfPresent([Lossy].self, forKey: .items) ?? []).compactMap(\.value)
    }
}

struct JellyfinMediaSegmentDTO: Decodable {
    let id: String?
    let itemID: String?
    let type: String
    let startTicks: Int64
    let endTicks: Int64
    enum CodingKeys: String, CodingKey {
        case id = "Id", itemID = "ItemId", type = "Type", startTicks = "StartTicks", endTicks = "EndTicks"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try? values.decodeIfPresent(String.self, forKey: .id)
        itemID = try? values.decodeIfPresent(String.self, forKey: .itemID)
        type = try values.decode(String.self, forKey: .type)
        startTicks = try Self.ticks(values, .startTicks)
        endTicks = try Self.ticks(values, .endTicks)
    }

    /// Jellyfin sends integer ticks; a server that serializes them as floating-point numbers is
    /// still read exactly enough for second-level markers.
    private static func ticks(_ values: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> Int64 {
        if let ticks = try? values.decode(Int64.self, forKey: key) { return ticks }
        let raw = try values.decode(Double.self, forKey: key)
        guard raw.isFinite, abs(raw) < 9e18 else {
            throw DecodingError.dataCorruptedError(forKey: key, in: values, debugDescription: "Invalid ticks")
        }
        return Int64(raw)
    }

    /// Jellyfin writes GUIDs without dashes; other compatible servers may use dashed or upper-case
    /// forms of the same identifier. This compares identity, not a fuzzy match.
    func belongs(to requestedItemID: String) -> Bool {
        guard let itemID else { return true }
        return Self.normalizedID(itemID) == Self.normalizedID(requestedItemID)
    }

    static func normalizedID(_ id: String) -> String {
        id.replacingOccurrences(of: "-", with: "").lowercased()
    }

    var mediaSegment: MediaSegment? {
        let kind: MediaSegmentKind
        switch type.lowercased() {
        case "intro": kind = .intro
        case "recap": kind = .recap
        case "outro", "credits": kind = .credits
        case "preview": kind = .preview
        default: return nil
        }
        return MediaSegment(kind: kind, startSeconds: Double(startTicks) / 10_000_000,
                            endSeconds: Double(endTicks) / 10_000_000)
    }
}

struct JellyfinServerInfo: Codable, Equatable {
    let serverName: String?
    let version: String?
    let id: String?
    /// "Jellyfin Server" on Jellyfin, "Emby Server" on Emby; absent on some compatible servers.
    var productName: String? = nil

    enum CodingKeys: String, CodingKey {
        case serverName = "ServerName"
        case version = "Version"
        case id = "Id"
        case productName = "ProductName"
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
    var studios: [JellyfinStudio]? = nil
    var criticRating: Double? = nil
    var mediaStreams: [JellyfinMediaStream]? = nil

    enum CodingKeys: String, CodingKey {
        case id = "Id", name = "Name", type = "Type", overview = "Overview", imageTags = "ImageTags", backdropImageTags = "BackdropImageTags", premiereDate = "PremiereDate", genres = "Genres", runTimeTicks = "RunTimeTicks", collectionType = "CollectionType", indexNumber = "IndexNumber", parentIndexNumber = "ParentIndexNumber", dateCreated = "DateCreated", communityRating = "CommunityRating", seriesName = "SeriesName", seriesID = "SeriesId", userData = "UserData", people = "People", providerIds = "ProviderIds"
        case studios = "Studios", criticRating = "CriticRating", mediaStreams = "MediaStreams"
    }
}

struct JellyfinStudio: Codable {
    let name: String?
    enum CodingKeys: String, CodingKey { case name = "Name" }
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

struct JellyfinMediaStream: Codable {
    let type: String
    let codec: String?
    let width: Int?
    let height: Int?
    var channels: Int? = nil
    var videoRangeType: String? = nil
    enum CodingKeys: String, CodingKey {
        case type = "Type", codec = "Codec", width = "Width", height = "Height"
        case channels = "Channels", videoRangeType = "VideoRangeType"
    }
}
