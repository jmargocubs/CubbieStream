import Foundation

// Independently implemented against the native v2 wire contract observed in Kyro Build 111.
// Native content IDs are deliberately never presented as MediaBrowser playback IDs.
enum SiloNativeCollectionsError: LocalizedError, Equatable {
    case invalidEndpoint, unauthorized, httpStatus(Int), invalidResponse, incompletePage
    case profileRequired, incorrectPIN

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint: "Enter a valid Silo server URL."
        case .unauthorized: "Authentication was rejected or the session expired."
        case .httpStatus(let code): "Silo returned HTTP \(code)."
        case .invalidResponse: "Silo returned an unexpected response."
        case .incompletePage: "The catalog response was incomplete."
        case .profileRequired: "Select a profile and enter its PIN if required."
        case .incorrectPIN: "The profile PIN was incorrect."
        }
    }
}

struct SiloNativeIdentity: Equatable, Sendable {
    let accountID: String
    let profileID: String
    let profileToken: String?

    init(accountID: String, profileID: String, profileToken: String? = nil) throws {
        guard !accountID.isEmpty, !profileID.isEmpty else { throw SiloNativeCollectionsError.profileRequired }
        self.accountID = accountID
        self.profileID = profileID
        self.profileToken = profileToken
    }
}

struct SiloNativeCollection: Equatable, Sendable {
    enum Kind: Hashable, Sendable { case curated(libraryID: String), personal }
    let id: String
    let title: String
    let artwork: URL?
    let itemCount: Int?
    let kind: Kind
}

struct SiloNativeMember: Equatable, Sendable {
    let contentID: String
    let title: String
    let type: String
    let poster: URL?
    let overview: String?
}

/// This transport does not own credentials or select a household profile. The caller must supply
/// an explicit native bearer AND an explicit profile identity from the same account for every read.
/// No native identifiers are ever cast to compatibility identifiers here.
struct SiloNativeCollectionsClient: Sendable {
    struct CatalogPage: Sendable {
        let items: [SiloNativeMember]
        let nextCursor: String?
    }
    struct NativeSeason: Sendable {
        let number: Int
        let title: String
    }
    struct NativeEpisode: Sendable {
        let id: String
        let title: String
        let seasonNumber: Int
        let episodeNumber: Int
        let overview: String?
        let still: URL?
    }

    func seasons(seriesID: String, bearer: String, identity: SiloNativeIdentity) async throws -> [NativeSeason] {
        let data = try await request("/api/v2/catalog/series/\(try segment(seriesID))/seasons",
                                     bearer: bearer, identity: identity)
        let list = try decode(SeasonList.self, data)
        guard list.page?.hasMore != true, list.page?.nextCursor == nil else {
            throw SiloNativeCollectionsError.incompletePage
        }
        return list.items.map { NativeSeason(number: $0.seasonNumber, title: $0.title) }
    }

    func episodes(seriesID: String, seasonNumber: Int, bearer: String,
                  identity: SiloNativeIdentity) async throws -> [NativeEpisode] {
        guard seasonNumber >= 0 else { throw SiloNativeCollectionsError.invalidEndpoint }
        let data = try await request("/api/v2/catalog/series/\(try segment(seriesID))/seasons/\(seasonNumber)/episodes",
                                     bearer: bearer, identity: identity)
        let list = try decode(EpisodeList.self, data)
        guard list.page?.hasMore != true, list.page?.nextCursor == nil else {
            throw SiloNativeCollectionsError.incompletePage
        }
        return list.items.map { NativeEpisode(id: $0.contentId, title: $0.title,
            seasonNumber: $0.seasonNumber, episodeNumber: $0.episodeNumber,
            overview: $0.overview, still: artworkURL($0.stillUrl)) }
    }
    struct Login: Equatable, Sendable {
        let accountID: String
        let accessToken: String
        let refreshToken: String
        let expiresIn: Int64
    }

    struct Profile: Equatable, Sendable { let id: String; let name: String; let hasPIN: Bool }
    struct Library: Equatable, Sendable { let id: String; let name: String; let type: String }

    let serverURL: URL
    let session: URLSession

    init(serverURL: URL, session: URLSession = .shared) throws {
        guard ["https", "http"].contains(serverURL.scheme?.lowercased() ?? ""),
              serverURL.host != nil, serverURL.user == nil, serverURL.password == nil,
              serverURL.query == nil, serverURL.fragment == nil else {
            throw SiloNativeCollectionsError.invalidEndpoint
        }
        self.serverURL = serverURL
        self.session = session
    }

    func login(username: String, password: String) async throws -> Login {
        let body = try JSONEncoder().encode(LoginBody(username: username, password: password))
        let data = try await request("/api/v2/auth/login", method: "POST", body: body)
        let response = try decode(LoginResponse.self, data)
        guard !response.user.id.isEmpty, !response.accessToken.isEmpty,
              !response.refreshToken.isEmpty, response.expiresIn > 0 else {
            throw SiloNativeCollectionsError.invalidResponse
        }
        return Login(accountID: response.user.id, accessToken: response.accessToken,
                     refreshToken: response.refreshToken, expiresIn: response.expiresIn)
    }

    /// Token renewal remains account-scoped; profile proof is never inferred from a bearer.
    func refresh(refreshToken: String) async throws -> Login {
        guard !refreshToken.isEmpty else { throw SiloNativeCollectionsError.unauthorized }
        let body = try JSONEncoder().encode(RefreshBody(refreshToken: refreshToken))
        let data = try await request("/api/v2/auth/refresh", method: "POST", body: body)
        let response = try decode(LoginResponse.self, data)
        guard !response.user.id.isEmpty, !response.accessToken.isEmpty,
              !response.refreshToken.isEmpty, response.expiresIn > 0 else {
            throw SiloNativeCollectionsError.invalidResponse
        }
        return Login(accountID: response.user.id, accessToken: response.accessToken,
                     refreshToken: response.refreshToken, expiresIn: response.expiresIn)
    }

    func selectProfile(_ profile: Profile, pin: String?, bearer: String, accountID: String) async throws -> SiloNativeIdentity {
        guard !profile.id.isEmpty, !accountID.isEmpty else { throw SiloNativeCollectionsError.profileRequired }
        if profile.hasPIN {
            guard let pin, !pin.isEmpty else { throw SiloNativeCollectionsError.profileRequired }
            let body = try JSONEncoder().encode(PINBody(pin: pin))
            let data = try await request("/api/v2/profiles/\(segment(profile.id))/verify-pin",
                                         method: "POST", body: body, bearer: bearer)
            let response = try decode(PINResponse.self, data)
            guard response.valid else { throw SiloNativeCollectionsError.incorrectPIN }
            guard let proof = response.profileToken, !proof.isEmpty else {
                throw SiloNativeCollectionsError.invalidResponse
            }
            return try SiloNativeIdentity(accountID: accountID, profileID: profile.id, profileToken: proof)
        }
        return try SiloNativeIdentity(accountID: accountID, profileID: profile.id)
    }

    func profiles(bearer: String) async throws -> [Profile] {
        let rows: [ProfileRow] = try await paged("/api/v2/profiles", bearer: bearer) { data in
            let list = try decode(ProfileList.self, data)
            return (list.items, list.page)
        }
        return rows.map { Profile(id: $0.id, name: $0.name, hasPIN: $0.hasPin) }
    }

    func libraries(bearer: String, identity: SiloNativeIdentity) async throws -> [Library] {
        let rows: [LibraryRow] = try await paged("/api/v2/user/libraries", bearer: bearer, identity: identity) { data in
            let list = try decode(LibraryList.self, data)
            return (list.items, list.page)
        }
        return rows.map { Library(id: $0.id, name: $0.name, type: $0.type) }
    }

    func catalog(type: String, bearer: String, identity: SiloNativeIdentity) async throws -> [SiloNativeMember] {
        var cursor: String?
        var seen = Set<String>()
        var result: [SiloNativeMember] = []
        for _ in 0..<100 {
            var query = ["type": type, "limit": "100"]
            if let cursor { query["cursor"] = cursor }
            let data = try await request("/api/v2/catalog", query: query, bearer: bearer, identity: identity)
            let page = try decode(MemberPage.self, data)
            result += page.items.map { SiloNativeMember(contentID: $0.contentId, title: $0.title,
                type: $0.type, poster: artworkURL($0.posterUrl), overview: $0.overview) }
            if !page.page.hasMore { return result }
            guard let next = page.page.nextCursor, !next.isEmpty, seen.insert(next).inserted else {
                throw SiloNativeCollectionsError.incompletePage
            }
            cursor = next
        }
        throw SiloNativeCollectionsError.incompletePage
    }

    func catalogPage(type: String, cursor: String?, bearer: String,
                     identity: SiloNativeIdentity) async throws -> CatalogPage {
        var query = ["type": type, "limit": "100"]
        if let cursor { query["cursor"] = cursor }
        let data = try await request("/api/v2/catalog", query: query, bearer: bearer, identity: identity)
        let page = try decode(MemberPage.self, data)
        guard !page.page.hasMore || (page.page.nextCursor?.isEmpty == false) else {
            throw SiloNativeCollectionsError.incompletePage
        }
        return CatalogPage(items: page.items.map {
            SiloNativeMember(contentID: $0.contentId, title: $0.title, type: $0.type,
                             poster: artworkURL($0.posterUrl), overview: $0.overview)
        }, nextCursor: page.page.hasMore ? page.page.nextCursor : nil)
    }

    func collections(libraryID: String, bearer: String, identity: SiloNativeIdentity) async throws -> [SiloNativeCollection] {
        let data = try await request("/api/v2/library/\(try segment(libraryID))/collections",
                                     bearer: bearer, identity: identity)
        let list = try decode(CuratedList.self, data)
        guard list.libraryId == libraryID else { throw SiloNativeCollectionsError.invalidResponse }
        var values: [SiloNativeCollection] = []
        func append(_ rows: [CollectionRow], kind: SiloNativeCollection.Kind) {
            values += rows.map { SiloNativeCollection(id: $0.id, title: $0.title,
                artwork: artworkURL($0.posterUrl), itemCount: $0.itemCount, kind: kind) }
        }
        let curated = SiloNativeCollection.Kind.curated(libraryID: libraryID)
        append(list.collections, kind: curated)
        if let ungrouped = list.ungrouped { append(ungrouped.collections, kind: curated) }
        for group in list.groups {
            append(group.collections, kind: group.kind == "user_collections" ? .personal : curated)
        }
        struct Key: Hashable { let kind: SiloNativeCollection.Kind; let id: String }
        var seen = Set<Key>()
        return values.filter { seen.insert(Key(kind: $0.kind, id: $0.id)).inserted }
    }

    func personalCollections(bearer: String, identity: SiloNativeIdentity) async throws -> [SiloNativeCollection] {
        let rows: [PersonalRow] = try await paged("/api/v2/collections", bearer: bearer, identity: identity) { data in
            let list = try decode(PersonalList.self, data)
            return (list.items, list.page)
        }
        return rows.map { SiloNativeCollection(id: $0.id, title: $0.name,
            artwork: artworkURL($0.posterUrl), itemCount: $0.itemCount, kind: .personal) }
    }

    private func paged<Row>(_ path: String, bearer: String, identity: SiloNativeIdentity? = nil,
                            parse: (Data) throws -> ([Row], Page?)) async throws -> [Row] {
        var rows: [Row] = []
        var cursor: String?
        var seen = Set<String>()
        for _ in 0..<100 {
            try Task.checkCancellation()
            let data = try await request(path, query: cursor.map { ["cursor": $0] } ?? [:],
                                         bearer: bearer, identity: identity)
            let (items, page) = try parse(data)
            rows += items
            guard page?.hasMore == true else {
                guard page?.nextCursor == nil else { throw SiloNativeCollectionsError.incompletePage }
                return rows
            }
            guard let next = page?.nextCursor, !next.isEmpty, seen.insert(next).inserted else {
                throw SiloNativeCollectionsError.incompletePage
            }
            cursor = next
        }
        throw SiloNativeCollectionsError.incompletePage
    }

    /// Reads every cursor under one immutable account/profile scope. Partial results are never
    /// returned on an HTTP failure, malformed continuation, duplicate cursor, or page limit.
    func members(of collection: SiloNativeCollection, bearer: String,
                 identity: SiloNativeIdentity) async throws -> [SiloNativeMember] {
        guard !collection.id.isEmpty else { throw SiloNativeCollectionsError.invalidResponse }
        var query = ["source": collection.kind == .personal ? "user_collection" : "library_collection",
                     "collection_id": collection.id, "limit": "100", "match": "all"]
        // Build 111 only sends library_id together with a media-scope type.
        // For a mixed collection, source + collection_id is the server's full scope.
        var seen = Set<String>()
        var result: [SiloNativeMember] = []
        for _ in 0..<100 {
            try Task.checkCancellation()
            let data = try await request("/api/v2/catalog", query: query, bearer: bearer, identity: identity)
            let page = try decode(MemberPage.self, data)
            result += page.items.map { SiloNativeMember(contentID: $0.contentId, title: $0.title,
                type: $0.type, poster: artworkURL($0.posterUrl), overview: $0.overview) }
            if !page.page.hasMore {
                guard page.page.nextCursor == nil else { throw SiloNativeCollectionsError.incompletePage }
                return result
            }
            guard let cursor = page.page.nextCursor, !cursor.isEmpty,
                  seen.insert(cursor).inserted else { throw SiloNativeCollectionsError.incompletePage }
            query["cursor"] = cursor
        }
        throw SiloNativeCollectionsError.incompletePage
    }

    private func request(_ path: String, method: String = "GET", query: [String: String] = [:],
                         body: Data? = nil, bearer: String? = nil,
                         identity: SiloNativeIdentity? = nil) async throws -> Data {
        guard bearer == nil || !(bearer ?? "").isEmpty,
              bearer != nil || identity == nil else { throw SiloNativeCollectionsError.unauthorized }
        var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false)
        let prefix = serverURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components?.path = (prefix.isEmpty ? "" : "/" + prefix) + path
        components?.queryItems = query.isEmpty ? nil : query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
        guard let url = components?.url else { throw SiloNativeCollectionsError.invalidEndpoint }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if let identity {
            request.setValue(identity.profileID, forHTTPHeaderField: "X-Profile-Id")
            if let proof = identity.profileToken { request.setValue(proof, forHTTPHeaderField: "X-Profile-Token") }
        }
        let (data, response) = try await session.data(for: request, delegate: SameOriginRedirects(origin: serverURL))
        guard let http = response as? HTTPURLResponse,
              http.url?.scheme == serverURL.scheme, http.url?.host == serverURL.host,
              http.url?.port == serverURL.port else { throw SiloNativeCollectionsError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 { throw SiloNativeCollectionsError.unauthorized }
            throw SiloNativeCollectionsError.httpStatus(http.statusCode)
        }
        return data
    }

    private func decode<Value: Decodable>(_ type: Value.Type, _ data: Data) throws -> Value {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(type, from: data) }
        catch { throw SiloNativeCollectionsError.invalidResponse }
    }

    private func segment(_ id: String) throws -> String {
        guard !id.isEmpty, !id.contains("/"), !id.contains(".."),
              let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#")))
        else { throw SiloNativeCollectionsError.invalidEndpoint }
        return encoded
    }

    private func artworkURL(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw, relativeTo: serverURL)?.absoluteURL,
              url.user == nil, url.password == nil,
              url.scheme == "https" || (url.scheme == "http" && url.host == serverURL.host && url.port == serverURL.port)
        else { return nil }
        return url
    }

    private struct LoginBody: Encodable { let username: String; let password: String }
    private struct RefreshBody: Encodable { let refreshToken: String }
    private struct PINBody: Encodable { let pin: String }
    private struct PINResponse: Decodable { let valid: Bool; let profileToken: String? }
    private struct LoginResponse: Decodable { let accessToken: String; let refreshToken: String; let expiresIn: Int64; let user: Account }
    private struct Account: Decodable { let id: String }
    private struct Page: Decodable { let hasMore: Bool; let nextCursor: String? }
    private struct ProfileList: Decodable { let items: [ProfileRow]; let page: Page? }
    private struct ProfileRow: Decodable { let id: String; let name: String; let hasPin: Bool }
    private struct LibraryList: Decodable { let items: [LibraryRow]; let page: Page? }
    private struct LibraryRow: Decodable { let id: String; let name: String; let type: String }
    private struct CollectionRow: Decodable {
        let id: String; let title: String; let posterUrl: String?; let itemCount: Int?
    }
    private struct Group: Decodable { let kind: String; let collections: [CollectionRow] }
    private struct Ungrouped: Decodable { let collections: [CollectionRow] }
    private struct CuratedList: Decodable {
        let libraryId: String; let collections: [CollectionRow]; let groups: [Group]; let ungrouped: Ungrouped?
    }
    private struct PersonalList: Decodable { let items: [PersonalRow]; let page: Page? }
    private struct PersonalRow: Decodable {
        let id: String; let name: String; let posterUrl: String?; let itemCount: Int?
    }
    private struct MemberPage: Decodable { let items: [MemberRow]; let page: Page }
    private struct SeasonList: Decodable { let items: [SeasonRow]; let page: Page? }
    private struct SeasonRow: Decodable { let seasonNumber: Int; let title: String }
    private struct EpisodeList: Decodable { let items: [EpisodeRow]; let page: Page? }
    private struct EpisodeRow: Decodable {
        let contentId: String; let title: String; let seasonNumber: Int; let episodeNumber: Int
        let overview: String?; let stillUrl: String?
    }
    private struct MemberRow: Decodable {
        let contentId: String; let title: String; let type: String; let posterUrl: String?; let overview: String?
    }

    private final class SameOriginRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let origin: URL
        init(origin: URL) { self.origin = origin }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            guard let url = request.url, url.scheme == origin.scheme, url.host == origin.host,
                  url.port == origin.port else { completionHandler(nil); return }
            completionHandler(request)
        }
    }
}
