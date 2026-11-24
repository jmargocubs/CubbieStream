import Foundation

/// Emby Server public or authenticated system info.
struct EmbyServerInfo: Codable, Equatable {
    let serverName: String?
    let version: String?
    let id: String?
    let productName: String?
    let localAddress: String?
    let wanAddress: String?

    enum CodingKeys: String, CodingKey {
        case serverName = "ServerName"
        case version = "Version"
        case id = "Id"
        case productName = "ProductName"
        case localAddress = "LocalAddress"
        case wanAddress = "WanAddress"
    }
}

/// User account info returned during authentication and user enumeration.
struct EmbyUser: Codable, Equatable {
    let id: String
    let name: String
    let policy: EmbyUserPolicy?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case policy = "Policy"
    }
}

/// Feature and playback permissions configured on the Emby server for an account.
struct EmbyUserPolicy: Codable, Equatable {
    let isAdministrator: Bool?
    let enableMediaPlayback: Bool?
    let enableAudioPlaybackTranscoding: Bool?
    let enableVideoPlaybackTranscoding: Bool?
    let enablePlaybackRemuxing: Bool?
    let enableContentDeletion: Bool?
    let enableContentDownloading: Bool?
    let blockedMediaFolders: [String]?
    let maxActiveSessions: Int?

    enum CodingKeys: String, CodingKey {
        case isAdministrator = "IsAdministrator"
        case enableMediaPlayback = "EnableMediaPlayback"
        case enableAudioPlaybackTranscoding = "EnableAudioPlaybackTranscoding"
        case enableVideoPlaybackTranscoding = "EnableVideoPlaybackTranscoding"
        case enablePlaybackRemuxing = "EnablePlaybackRemuxing"
        case enableContentDeletion = "EnableContentDeletion"
        case enableContentDownloading = "EnableContentDownloading"
        case blockedMediaFolders = "BlockedMediaFolders"
        case maxActiveSessions = "MaxActiveSessions"
    }
}

struct EmbyAuthResponse: Codable, Equatable {
    let accessToken: String
    let serverID: String?
    let user: EmbyUser

    enum CodingKeys: String, CodingKey {
        case accessToken = "AccessToken"
        case serverID = "ServerId"
        case user = "User"
    }
}

/// Chapter and marker structure in Emby. Unlike Jellyfin, which provides a separate
/// MediaSegments API, Emby embeds intro and credit markers as specialized chapter types.
struct EmbyChapterInfo: Codable, Equatable {
    let startPositionTicks: Int64
    let name: String?
    let markerType: String?

    enum CodingKeys: String, CodingKey {
        case startPositionTicks = "StartPositionTicks"
        case name = "Name"
        case markerType = "MarkerType"
    }

    init(startPositionTicks: Int64, name: String? = nil, markerType: String? = nil) {
        self.startPositionTicks = startPositionTicks
        self.name = name
        self.markerType = markerType
    }
}

struct EmbyUserData: Codable, Equatable {
    let played: Bool?
    let isFavorite: Bool?
    let playbackPositionTicks: Int64?
    let unplayedItemCount: Int?

    enum CodingKeys: String, CodingKey {
        case played = "Played"
        case isFavorite = "IsFavorite"
        case playbackPositionTicks = "PlaybackPositionTicks"
        case unplayedItemCount = "UnplayedItemCount"
    }
}

struct EmbyPerson: Codable, Equatable {
    let name: String
    let role: String?
    let type: String?
    let primaryImageTag: String?
    let id: String?

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case role = "Role"
        case type = "Type"
        case primaryImageTag = "PrimaryImageTag"
        case id = "Id"
    }
}

struct EmbyStudio: Codable, Equatable {
    let name: String?
    enum CodingKeys: String, CodingKey { case name = "Name" }
}

struct EmbyMediaStream: Codable, Equatable {
    let type: String
    let codec: String?
    let width: Int?
    let height: Int?
    var channels: Int? = nil
    var videoRangeType: String? = nil
    var index: Int? = nil
    var isDefault: Bool? = nil
    var isForced: Bool? = nil
    var language: String? = nil
    var displayTitle: String? = nil
    var isTextSubtitleStream: Bool? = nil
    var supportsExternalStream: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case type = "Type"
        case codec = "Codec"
        case width = "Width"
        case height = "Height"
        case channels = "Channels"
        case videoRangeType = "VideoRangeType"
        case index = "Index"
        case isDefault = "IsDefault"
        case isForced = "IsForced"
        case language = "Language"
        case displayTitle = "DisplayTitle"
        case isTextSubtitleStream = "IsTextSubtitleStream"
        case supportsExternalStream = "SupportsExternalStream"
    }
}

struct EmbyMediaSource: Codable, Identifiable, Equatable {
    let id: String
    let container: String?
    let name: String?
    let path: String?
    let size: Int64?
    let bitrate: Int64?
    let runTimeTicks: Int64?
    let supportsDirectPlay: Bool
    let supportsDirectStream: Bool
    let supportsTranscoding: Bool
    let directStreamUrl: String?
    let transcodingUrl: String?
    let mediaStreams: [EmbyMediaStream]?
    let chapters: [EmbyChapterInfo]?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case container = "Container"
        case name = "Name"
        case path = "Path"
        case size = "Size"
        case bitrate = "Bitrate"
        case runTimeTicks = "RunTimeTicks"
        case supportsDirectPlay = "SupportsDirectPlay"
        case supportsDirectStream = "SupportsDirectStream"
        case supportsTranscoding = "SupportsTranscoding"
        case directStreamUrl = "DirectStreamUrl"
        case transcodingUrl = "TranscodingUrl"
        case mediaStreams = "MediaStreams"
        case chapters = "Chapters"
    }

    private static let aetherContainers: Set<String> = [
        "mkv", "matroska", "mp4", "m4v", "mov", "webm", "avi", "ts", "mpegts", "asf", "wmv", "flv", "ogg", "ogv"
    ]

    var containerNames: [String] {
        (container ?? "").lowercased().split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var isAetherCompatible: Bool {
        let names = containerNames
        return names.isEmpty || names.contains(where: Self.aetherContainers.contains)
    }

    var displayContainer: String? {
        let names = containerNames
        if names.contains("mp4") { return "mp4" }
        return names.first(where: Self.aetherContainers.contains) ?? names.first
    }
}

struct EmbyItem: Codable, Identifiable {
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
    let userData: EmbyUserData?
    let people: [EmbyPerson]?
    var providerIds: [String: String]? = nil
    var studios: [EmbyStudio]? = nil
    var criticRating: Double? = nil
    var mediaStreams: [EmbyMediaStream]? = nil
    var mediaSources: [EmbyMediaSource]? = nil
    var chapters: [EmbyChapterInfo]? = nil

    enum CodingKeys: String, CodingKey {
        case id = "Id", name = "Name", type = "Type", overview = "Overview"
        case imageTags = "ImageTags", backdropImageTags = "BackdropImageTags"
        case premiereDate = "PremiereDate", genres = "Genres", runTimeTicks = "RunTimeTicks"
        case collectionType = "CollectionType", indexNumber = "IndexNumber", parentIndexNumber = "ParentIndexNumber"
        case dateCreated = "DateCreated", communityRating = "CommunityRating", criticRating = "CriticRating"
        case seriesName = "SeriesName", seriesID = "SeriesId", userData = "UserData"
        case people = "People", providerIds = "ProviderIds", studios = "Studios"
        case mediaStreams = "MediaStreams", mediaSources = "MediaSources", chapters = "Chapters"
    }
}

struct EmbyPlaybackInfo: Decodable {
    let mediaSources: [EmbyMediaSource]
    let playSessionID: String?
    let errorCode: String?

    enum CodingKeys: String, CodingKey {
        case mediaSources = "MediaSources"
        case playSessionID = "PlaySessionId"
        case errorCode = "ErrorCode"
    }
}

struct EmbyPlaybackReport: Encodable {
    let eventName: String?
    let itemID: String
    let mediaSourceID: String
    let playSessionID: String?
    let positionTicks: Int64?
    let playMethod: String?
    let isPaused: Bool?
    let canSeek: Bool?
    let audioStreamIndex: Int?
    let subtitleStreamIndex: Int?
    let isMuted: Bool?
    let volumeLevel: Int?
    let playbackRate: Float?

    enum CodingKeys: String, CodingKey {
        case eventName = "EventName"
        case itemID = "ItemId"
        case mediaSourceID = "MediaSourceId"
        case playSessionID = "PlaySessionId"
        case positionTicks = "PositionTicks"
        case playMethod = "PlayMethod"
        case isPaused = "IsPaused"
        case canSeek = "CanSeek"
        case audioStreamIndex = "AudioStreamIndex"
        case subtitleStreamIndex = "SubtitleStreamIndex"
        case isMuted = "IsMuted"
        case volumeLevel = "VolumeLevel"
        case playbackRate = "PlaybackRate"
    }
}

struct EmbyItemsResponse: Codable {
    let items: [EmbyItem]
    let totalRecordCount: Int?
    let startIndex: Int?
    enum CodingKeys: String, CodingKey {
        case items = "Items"
        case totalRecordCount = "TotalRecordCount"
        case startIndex = "StartIndex"
    }
}

struct EmbyItemsPage {
    let items: [EmbyItem]
    let totalCount: Int
    var reportedTotalCount: Int? = nil
}

struct EmbyPlaybackInfoRequest: Encodable {
    let userID: String
    let deviceProfile: EmbyDeviceProfile
    enum CodingKeys: String, CodingKey {
        case userID = "UserId"
        case deviceProfile = "DeviceProfile"
    }
}

struct EmbyDeviceProfile: Encodable {
    let name: String
    let maxStreamingBitrate: Int64
    let directPlayProfiles: [EmbyDirectPlayProfile]
    let transcodingProfiles: [EmbyTranscodingProfile]
    let subtitleProfiles: [EmbySubtitleProfile]

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case maxStreamingBitrate = "MaxStreamingBitrate"
        case directPlayProfiles = "DirectPlayProfiles"
        case transcodingProfiles = "TranscodingProfiles"
        case subtitleProfiles = "SubtitleProfiles"
    }

    static let aetherEngine = EmbyDeviceProfile(
        name: "KyroX-AetherEngine",
        maxStreamingBitrate: 140_000_000,
        directPlayProfiles: [
            EmbyDirectPlayProfile(
                type: "Video",
                container: "mkv,mp4,m4v,mov,webm,avi,ts,mpegts,asf,wmv,flv,ogg,ogv",
                videoCodec: "h264,hevc,h265,av1,vp9,vp8,mpeg2video,mpeg4,vc1",
                audioCodec: "aac,ac3,eac3,dts,truehd,flac,alac,mp3,mp2,opus,vorbis,pcm"
            )
        ],
        transcodingProfiles: [
            EmbyTranscodingProfile(
                type: "Video",
                context: "Streaming",
                protocolName: "hls",
                container: "ts",
                videoCodec: "h264",
                audioCodec: "aac"
            )
        ],
        subtitleProfiles: [
            EmbySubtitleProfile(format: "vtt", method: "External"),
            EmbySubtitleProfile(format: "srt", method: "External")
        ]
    )
}

struct EmbyDirectPlayProfile: Encodable {
    let type: String
    let container: String
    let videoCodec: String
    let audioCodec: String

    enum CodingKeys: String, CodingKey {
        case type = "Type"
        case container = "Container"
        case videoCodec = "VideoCodec"
        case audioCodec = "AudioCodec"
    }
}

struct EmbyTranscodingProfile: Encodable {
    let type: String
    let context: String
    let protocolName: String
    let container: String
    let videoCodec: String
    let audioCodec: String

    enum CodingKeys: String, CodingKey {
        case type = "Type"
        case context = "Context"
        case protocolName = "Protocol"
        case container = "Container"
        case videoCodec = "VideoCodec"
        case audioCodec = "AudioCodec"
    }
}

struct EmbySubtitleProfile: Encodable {
    let format: String
    let method: String

    enum CodingKeys: String, CodingKey {
        case format = "Format"
        case method = "Method"
    }
}
