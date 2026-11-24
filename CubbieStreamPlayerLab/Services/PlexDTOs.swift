import Foundation

struct PlexPIN: Decodable {
    let id: Int
    let code: String
    let expiresAt: Date?
    let authToken: String?
    enum CodingKeys: String, CodingKey { case id, code, expiresAt, authToken }
}

struct PlexAccount: Decodable {
    let id: Int
    let username: String
}

struct PlexResource: Decodable {
    struct Connection: Decodable {
        let uri: String
        let local: Bool
        let relay: Bool?
        let protocolName: String?
        enum CodingKeys: String, CodingKey { case uri, local, relay; case protocolName = "protocol" }
    }
    let name: String
    let clientIdentifier: String
    let accessToken: String?
    let owned: Bool
    let provides: String?
    let connections: [Connection]
}

struct PlexContainer: Decodable {
    let MediaContainer: Body
    struct Body: Decodable {
        let size: Int?
        let totalSize: Int?
        let Directory: [Directory]?
        let Metadata: [Metadata]?
    }
    struct Directory: Decodable {
        let key: String
        let title: String
        let type: String?
    }
    struct Metadata: Decodable {
        let ratingKey: String
        let title: String
        let type: String
        let summary: String?
        let year: Int?
        let thumb: String?
        let art: String?
        let duration: Int?
        let viewOffset: Int?
        let viewCount: Int?
        let parentTitle: String?
        let grandparentTitle: String?
        let grandparentRatingKey: String?
        let parentIndex: Int?
        let index: Int?
    }
}
