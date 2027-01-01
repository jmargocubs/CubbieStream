import Foundation

private final class FixtureProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, String))!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, body) = try Self.handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                           httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

private func refreshJSON(_ request: URLRequest) throws -> [String: String]? {
    let body: Data
    if let buffered = request.httpBody {
        body = buffered
    } else if let stream = request.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var bytes = [UInt8](repeating: 0, count: 256)
        var data = Data()
        while true {
            let count = stream.read(&bytes, maxLength: bytes.count)
            if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeContentData) }
            if count == 0 { break }
            data.append(contentsOf: bytes.prefix(count))
        }
        body = data
    } else {
        return nil
    }
    return try JSONDecoder().decode([String: String].self, from: body)
}

@main
struct SiloNativeCollectionsClientTests {
    static func main() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureProtocol.self]
        let client = try SiloNativeCollectionsClient(serverURL: URL(string: "https://fixture.invalid/silo")!,
                                                     session: URLSession(configuration: configuration))
        let identity = try SiloNativeIdentity(accountID: "owner", profileID: "child", profileToken: "proof")
        FixtureProtocol.handler = { request in
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer bearer")
            precondition(request.value(forHTTPHeaderField: "X-Profile-Id") == "child")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems ?? []
            let cursor = query.first { $0.name == "cursor" }?.value
            if cursor == nil {
                return (200, #"{"items":[{"content_id":"m1","title":"Movie One","type":"movie","tmdb_id":"42","imdb_id":"tt0042","tvdb_id":88,"poster_url":"https://fixture.invalid/art/poster/w480.rev.jpg?sig=secret"}],"page":{"has_more":true,"next_cursor":"opaque+/="}}"#)
            }
            precondition(cursor == "opaque+/=")
            return (200, #"{"items":[{"content_id":"m2","title":"Movie Two","type":"movie","tmdb_id":49},{"content_id":"m3","title":"Movie Three","type":"movie","tmdb_id":{"bad":1}}],"page":{"has_more":false}}"#)
        }
        let firstCatalog = try await client.catalogPage(type: "movie", cursor: nil, bearer: "bearer", identity: identity)
        let secondCatalog = try await client.catalogPage(type: "movie", cursor: firstCatalog.nextCursor,
                                                         bearer: "bearer", identity: identity)
        precondition(firstCatalog.items.map(\.contentID) == ["m1"] &&
                     secondCatalog.items.map(\.contentID) == ["m2", "m3"] && secondCatalog.nextCursor == nil)
        let media = firstCatalog.items[0].mediaItem(kind: .movie)
        let unified = UnifiedProviderMapping.item(media, providerID: UnifiedProviderID("silo-native:fixture"))!
        precondition(unified.externalIDs.tmdb == "42" && unified.externalIDs.imdb == "tt0042" && unified.externalIDs.tvdb == "88")
        precondition(secondCatalog.items.map { $0.mediaItem(kind: .movie).tmdbID } == [49, nil])
        let locator = unified.availability[0].artwork!.poster!
        let original = ArtworkRequestKey(scope: "silo-native:fixture", url: media.imageURL!, pixelWidth: 480)
        let restored = ArtworkRequestKey(scope: "silo-native:fixture", url: locator, pixelWidth: 480)
        precondition(original == restored && original.sourceID == restored.sourceID)
        let persisted = try JSONEncoder().encode(unified)
        precondition(!String(decoding: persisted, as: UTF8.self).contains("secret"))
        precondition(ArtworkRequestKey(scope: "silo-native:other", url: locator, pixelWidth: 480).sourceID != restored.sourceID)
        FixtureProtocol.handler = { request in
            precondition(request.value(forHTTPHeaderField: "X-Profile-Id") == "child")
            if request.url!.path.hasSuffix("/seasons") {
                return (200, #"{"items":[{"season_number":1,"title":"Season 1"}]}"#)
            }
            precondition(request.url!.path.hasSuffix("/seasons/1/episodes"))
            return (200, #"{"items":[{"content_id":"ep-1","title":"Pilot","season_number":1,"episode_number":1,"still_url":"/still/1"}]}"#)
        }
        let nativeSeasons = try await client.seasons(seriesID: "show-1", bearer: "bearer", identity: identity)
        let nativeEpisodes = try await client.episodes(seriesID: "show-1", seasonNumber: 1,
                                                      bearer: "bearer", identity: identity)
        precondition(nativeSeasons.map(\.number) == [1] && nativeEpisodes.map(\.id) == ["ep-1"])
        precondition(nativeEpisodes.first?.still?.path == "/still/1")
        FixtureProtocol.handler = { request in
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer bearer")
            precondition(request.value(forHTTPHeaderField: "X-Profile-Id") == "child")
            precondition(request.value(forHTTPHeaderField: "X-Profile-Token") == "proof")
            switch request.url!.path {
            case "/silo/api/v2/history":
                if request.url?.query?.contains("cursor=") == true {
                    return (200, #"{"items":[{"content_id":"show","type":"series","title":"Show","watch":{"media_item_id":"opaque-anchor","completed":true}}],"page":{"has_more":false}}"#)
                }
                return (200, #"{"items":[{"content_id":"movie","type":"movie","title":"Movie","watch":{"media_item_id":"movie","completed":true}},{"content_id":"unfinished","type":"series","title":"Unfinished","watch":{"media_item_id":"incomplete","completed":false}}],"page":{"has_more":true,"next_cursor":"opaque"}}"#)
            case "/silo/api/v2/catalog/series/show/seasons":
                return (200, #"{"items":[{"season_number":2,"title":"Two"},{"season_number":0,"title":"Specials"},{"season_number":1,"title":"One"}]}"#)
            case "/silo/api/v2/catalog/series/show/seasons/1/episodes":
                return (200, #"{"items":[{"content_id":"opaque-anchor","title":"Finale","season_number":1,"episode_number":8}]}"#)
            case "/silo/api/v2/catalog/series/show/seasons/2/episodes":
                return (200, #"{"items":[{"content_id":"native-next","title":"Next","season_number":2,"episode_number":3,"files":[{"file_id":"file"}],"user_data":{"played":false}},{"content_id":"already-seen","title":"Repeat","season_number":2,"episode_number":1,"user_data":{"played":true}},{"content_id":"not-in-library","title":"Missing","season_number":2,"episode_number":2,"files":[]}]}"#)
            default: preconditionFailure("Next Up requested a route outside native history and episode inventory")
            }
        }
        let nextUp = try await client.nextUp(bearer: "bearer", identity: identity)
        precondition(nextUp.failures == 0 && nextUp.items.map(\.contentID) == ["native-next"])
        precondition(nextUp.items.first?.seriesID == "show" && nextUp.items.first?.season == 2 && nextUp.items.first?.episode == 3)
        FixtureProtocol.handler = { request in
            let path = request.url!.path
            if path.hasSuffix("/items/movie-1") {
                return (200, #"{"versions":[{"file_id":"42","resolution":"1080p","container":"mkv","codec_video":"h264","codec_audio":"aac"}],"poster_url":"/poster/1"}"#)
            }
            if path.hasSuffix("/playback/capabilities") {
                return (200, #"{"installation_id":"install-1","allowed":true,"protocol_versions":[3],"features":["playback_plan_v3"]}"#)
            }
            if path.hasSuffix("/playback/start") {
                precondition(request.httpMethod == "POST")
                var bodyData = request.httpBody ?? Data()
                if bodyData.isEmpty, let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    while stream.hasBytesAvailable {
                        let count = stream.read(&buffer, maxLength: buffer.count)
                        if count <= 0 { break }
                        bodyData.append(contentsOf: buffer.prefix(count))
                    }
                }
                let body = try JSONSerialization.jsonObject(with: bodyData) as! [String: Any]
                precondition(body["file_id"] as? String == "42")
                precondition(body["profile_id"] as? String == "child")
                precondition(body["installation_id"] as? String == "install-1")
                let deliveries = (body["client_playback_context"] as! [String: Any])["deliveries"] as! [String: [String: Any]]
                precondition(Set(deliveries.keys) == ["original_http", "progressive", "hls"])
                precondition(deliveries["original_http"]?["validated_claims"] as? [String] == ["client_managed_dynamic_range_v1"])
                precondition(deliveries["hls"]?["validated_claims"] as? [String] == [])
                precondition(deliveries["progressive"]?["validated_claims"] as? [String] == [])
                precondition(deliveries["progressive"]?["enabled"] as? Bool == false)
                return (201, #"{"outcome":"playable","session_id":"session-1","playback_plan":{"delivery":"original_http","stream":{"url":"/api/v2/stream/session-1","container":"mkv","headers":{"Authorization":"Bearer stream"}}}}"#)
            }
            preconditionFailure("Unexpected native playback path: \(path)")
        }
        let detail = try await client.detail(itemID: "movie-1", bearer: "bearer", identity: identity)
        precondition(detail.versions.first?.fileID == "42" && detail.poster?.path == "/poster/1")
        let plan = try await client.startPlayback(fileID: "42", profileID: "child", bearer: "bearer",
                                                   identity: identity, startSeconds: nil)
        precondition(plan.sessionID == "session-1" && plan.url.path == "/silo/api/v2/stream/session-1")
        FixtureProtocol.handler = { request in
            if request.url!.path.hasSuffix("/playback/capabilities") {
                return (200, #"{"installation_id":"install-1","allowed":true,"protocol_versions":[3],"features":["playback_plan_v3"]}"#)
            }
            return (201, #"{"protocol_version":3,"server_features":[],"outcome":"playable","session_id":"s2","playback_plan":{"delivery":"server_remux_hls","stream":{"url":"/playback/transcode/s2/st/token/master.m3u8","protocol":"hls","headers":{},"header_refresh":"none"},"timeline":{"timeline_offset_seconds":598.5}}}"#)
        }
        let hls = try await client.startPlayback(fileID: "42", profileID: "child", bearer: "bearer",
                                                 identity: identity, startSeconds: 600)
        precondition(hls.container == "hls" && hls.timelineOrigin == 598.5)
        precondition(hls.url.path == "/silo/api/v2/playback/transcode/s2/st/token/master.m3u8")
        FixtureProtocol.handler = { _ in (200, #"{"backdrop_url":"","series_backdrop_url":"/series/1","versions":[]}"#) }
        let episodeDetail = try await client.detail(itemID: "ep-1", bearer: "bearer", identity: identity)
        precondition(episodeDetail.backdrop?.path == "/series/1")
        var detailReads = 0
        FixtureProtocol.handler = { request in
            precondition(request.url!.path.hasSuffix("/catalog/items/movie-1"))
            detailReads += 1
            return (200, #"{"poster_url":"https://fixture.invalid/poster/1","versions":[]}"#)
        }
        let detailCache = SiloNativeCollectionsClient.DetailCache()
        for _ in 0..<4 {
            _ = try await client.detail(itemID: "movie-1", bearer: "bearer", identity: identity,
                includeVersions: false, cache: detailCache, scope: .init("silo-native:child"))
        }
        precondition(detailReads == 1, "Artwork detail is reused across recreated cards")
        _ = try await client.detail(itemID: "movie-1", bearer: "bearer", identity: identity,
            includeVersions: false, cache: detailCache, scope: .init("silo-native:other"))
        precondition(detailReads == 2, "Profiles must not share detail results")
        _ = try await client.detail(itemID: "movie-1", bearer: "bearer", identity: identity,
            cache: detailCache, scope: .init("silo-native:child"))
        precondition(detailReads == 3, "Playback bypasses the artwork cache")
        var paths: [String] = []
        FixtureProtocol.handler = { request in
            let url = request.url!
            paths.append(url.path)
            if url.path.hasSuffix("/auth/login") {
                precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
                precondition(request.httpMethod == "POST")
                // URLSession may supply the body as httpBodyStream to URLProtocol.
                return (200, #"{"user":{"id":"owner"},"access_token":"bearer","refresh_token":"refresh","expires_in":3600}"#)
            }
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer bearer")
            if url.path.hasSuffix("/profiles") {
                return (200, #"{"items":[{"id":"child","name":"Child","has_pin":true}]}"#)
            }
            precondition(request.value(forHTTPHeaderField: "X-Profile-Id") == "child")
            precondition(request.value(forHTTPHeaderField: "X-Profile-Token") == "proof")
            switch url.path {
            case "/silo/api/v2/user/libraries":
                return (200, #"{"items":[{"id":"movie-lib","name":"Movies","type":"movie"},{"id":"tv-lib","name":"Shows","type":"show"}]}"#)
            case "/silo/api/v2/library/movie-lib/collections":
                return (200, #"{"library_id":"movie-lib","collections":[{"id":"curated","title":"Favorites","poster_url":"/art/1","item_count":3}],"groups":[{"kind":"user_collections","collections":[{"id":"personal","title":"Family","item_count":2}]}],"ungrouped":{"collections":[{"id":"curated","title":"Favorites","item_count":3}]}}"#)
            case "/silo/api/v2/collections":
                return (200, #"{"items":[{"id":"personal","name":"Family","item_count":2}],"groups":[]}"#)
            case "/silo/api/v2/catalog":
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
                let value = { (key: String) in query.first(where: { $0.name == key })?.value }
                if value("collection_id") == "personal" {
                    precondition(value("source") == "user_collection" && value("library_id") == nil)
                    return (200, #"{"items":[{"content_id":"native-personal","title":"Family Movie","type":"movie"}],"page":{"has_more":false}}"#)
                }
                precondition(value("collection_id") == "curated" && value("source") == "library_collection")
                precondition(value("library_id") == "movie-lib")
                precondition(value("type") == "movie")
                if value("cursor") == nil {
                    return (200, #"{"items":[{"content_id":"native-1","title":"Movie","type":"movie"},{"content_id":"native-2","title":"Series","type":"series"}],"page":{"has_more":true,"next_cursor":"opaque+/="}}"#)
                }
                precondition(value("cursor") == "opaque+/=")
                return (200, #"{"items":[{"content_id":"native-3","title":"Another","type":"movie"}],"page":{"has_more":false}}"#)
            default: preconditionFailure("Unexpected path: \(url.path)")
            }
        }
        let auth = try await client.login(username: "sam", password: "password")
        precondition(auth.accountID == identity.accountID)
        precondition(auth.expiresIn == 3600)
        FixtureProtocol.handler = { request in
            precondition(request.url!.path.hasSuffix("/auth/refresh"))
            precondition(request.httpMethod == "POST")
            precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            guard try refreshJSON(request) == ["refresh_token": "refresh"] else {
                return (422, #"{"code":"validation_failed"}"#)
            }
            return (200, #"{"user":{"id":"owner"},"access_token":"new-bearer","refresh_token":"new-refresh","expires_in":1800}"#)
        }
        let renewed = try await client.refresh(refreshToken: auth.refreshToken)
        precondition(renewed.accountID == auth.accountID && renewed.expiresIn == 1800
                     && renewed.accessToken == "new-bearer" && renewed.refreshToken == "new-refresh")
        FixtureProtocol.handler = { request in
            precondition(request.url!.path.hasSuffix("/profiles/child/verify-pin"))
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer bearer")
            return (200, #"{"valid":true,"profile_token":"proof"}"#)
        }
        let selected = try await client.selectProfile(.init(id: "child", name: "Child", hasPIN: true),
                                                       pin: "1234", bearer: auth.accessToken, accountID: auth.accountID)
        precondition(selected == identity)
        let noPIN = try await client.selectProfile(.init(id: "adult", name: "Adult", hasPIN: false),
                                                    pin: nil, bearer: auth.accessToken, accountID: auth.accountID)
        precondition(noPIN.profileID == "adult" && noPIN.profileToken == nil)
        FixtureProtocol.handler = { _ in (200, #"{"valid":false}"#) }
        do {
            _ = try await client.selectProfile(.init(id: "child", name: "Child", hasPIN: true),
                                               pin: "bad", bearer: auth.accessToken, accountID: auth.accountID)
            preconditionFailure("Wrong PIN was accepted")
        } catch SiloNativeCollectionsError.incorrectPIN {}
        FixtureProtocol.handler = { request in
            let url = request.url!
            paths.append(url.path)
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer bearer")
            if url.path.hasSuffix("/profiles") {
                return (200, #"{"items":[{"id":"child","name":"Child","has_pin":true}]}"#)
            }
            precondition(request.value(forHTTPHeaderField: "X-Profile-Id") == "child")
            precondition(request.value(forHTTPHeaderField: "X-Profile-Token") == "proof")
            switch url.path {
            case "/silo/api/v2/user/libraries":
                return (200, #"{"items":[{"id":"movie-lib","name":"Movies","type":"movie"},{"id":"tv-lib","name":"Shows","type":"show"}]}"#)
            case "/silo/api/v2/library/movie-lib/collections":
                return (200, #"{"library_id":"movie-lib","collections":[{"id":"curated","title":"Favorites","poster_url":"/art/1","item_count":3}],"groups":[{"kind":"user_collections","collections":[{"id":"personal","title":"Family","item_count":2}]}],"ungrouped":{"collections":[{"id":"curated","title":"Favorites","item_count":3}]}}"#)
            case "/silo/api/v2/collections":
                return (200, #"{"items":[{"id":"personal","name":"Family","item_count":2}],"groups":[]}"#)
            case "/silo/api/v2/catalog":
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
                let value = { (key: String) in query.first(where: { $0.name == key })?.value }
                if value("collection_id") == "personal" {
                    precondition(value("source") == "user_collection" && value("library_id") == nil)
                    return (200, #"{"items":[{"content_id":"native-personal","title":"Family Movie","type":"movie"}],"page":{"has_more":false}}"#)
                }
                precondition(value("collection_id") == "curated" && value("source") == "library_collection")
                precondition(value("library_id") == "movie-lib")
                if value("cursor") == nil {
                    return (200, #"{"items":[{"content_id":"native-1","title":"Movie","type":"movie"},{"content_id":"native-2","title":"Series","type":"series"}],"page":{"has_more":true,"next_cursor":"opaque+/="}}"#)
                }
                precondition(value("cursor") == "opaque+/=")
                return (200, #"{"items":[{"content_id":"native-3","title":"Another","type":"movie"}],"page":{"has_more":false}}"#)
            default: preconditionFailure("Unexpected path: \(url.path)")
            }
        }
        let profiles = try await client.profiles(bearer: auth.accessToken)
        precondition(profiles == [.init(id: "child", name: "Child", hasPIN: true)])
        let libraries = try await client.libraries(bearer: auth.accessToken, identity: identity)
        precondition(libraries.count == 2)
        let curated = try await client.collections(libraryID: "movie-lib", bearer: auth.accessToken, identity: identity)
        precondition(curated.count == 2 && curated.first?.artwork?.path == "/art/1")
        precondition(curated.last?.kind == .personal)
        let personal = try await client.personalCollections(bearer: auth.accessToken, identity: identity)
        precondition(personal.count == 1)
        let members = try await client.members(of: curated[0], bearer: auth.accessToken,
                                               identity: identity, mediaType: "movie")
        precondition(members.map(\.type) == ["movie", "series", "movie"])
        let personalMembers = try await client.members(of: personal[0], bearer: auth.accessToken, identity: identity)
        precondition(personalMembers.map(\.contentID) == ["native-personal"])
        precondition(paths.filter { $0.hasSuffix("/catalog") }.count == 3)

        FixtureProtocol.handler = { request in
            let url = request.url!
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            let param = { (key: String) in query.first { $0.name == key }?.value }
            precondition(request.value(forHTTPHeaderField: "X-Profile-Id") == "child")
            if url.path.hasSuffix("/home/sections") {
                return (200, #"{"sections":[{"id":"resume-1","section_type":"continue_watching","title":"Continue Watching","items":[{"content_id":"episode-1","type":"episode","title":"Pilot","series_id":"show-1","series_title":"Show","season_number":1,"episode_number":1,"runtime":42,"position_seconds":123,"backdrop_url":"/art/still.webp"}]}]}"#)
            }
            precondition(param("source") == "library_collection" && param("collection_id") == "curated")
            precondition(param("library_id") == nil && param("type") == nil && param("limit") == "60")
            return (200, #"{"items":[{"content_id":"show-1","type":"tvshows","title":"Show"},{"content_id":"episode-1","type":"episode","title":"Pilot","series_id":"show-1","season_number":1,"episode_number":1}],"page":{"has_more":false}}"#)
        }
        let mixed = try await client.members(of: curated[0], bearer: auth.accessToken, identity: identity)
        precondition(mixed.map(\.videoType) == ["series", "episode"])
        let home = try await client.home(bearer: auth.accessToken, identity: identity)
        precondition(home.first?.kind == "continue_watching")
        precondition(home.first?.items.first?.seconds == 123 && home.first?.items.first?.runtimeMinutes == 42)
        precondition(home.first?.items.first?.backdrop?.path == "/art/still.webp")

        FixtureProtocol.handler = { request in
            let cursor = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems?
                .first(where: { $0.name == "cursor" })?.value
            precondition(request.value(forHTTPHeaderField: "X-Profile-Id") == "child")
            if cursor == nil {
                return (200, #"{"items":[{"id":"first","name":"First","item_count":1}],"page":{"has_more":true,"next_cursor":"opaque+/="}}"#)
            }
            precondition(cursor == "opaque+/=")
            return (200, #"{"items":[{"id":"second","name":"Second","item_count":2}],"page":{"has_more":false}}"#)
        }
        let pagedPersonal = try await client.personalCollections(bearer: auth.accessToken, identity: identity)
        precondition(pagedPersonal.map(\.id) == ["first", "second"])
        FixtureProtocol.handler = { request in
            let cursor = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems?
                .first(where: { $0.name == "cursor" })?.value
            if cursor == nil {
                return (200, #"{"items":[{"id":"one","name":"One","has_pin":false}],"page":{"has_more":true,"next_cursor":"more"}}"#)
            }
            return (200, #"{"items":[{"id":"two","name":"Two","has_pin":true}],"page":{"has_more":false}}"#)
        }
        let pagedProfiles = try await client.profiles(bearer: auth.accessToken)
        precondition(pagedProfiles.map(\.id) == ["one", "two"])
        FixtureProtocol.handler = { request in
            let cursor = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems?
                .first(where: { $0.name == "cursor" })?.value
            if cursor == nil {
                return (200, #"{"items":[{"id":"a","name":"A","type":"movie"}],"page":{"has_more":true,"next_cursor":"more"}}"#)
            }
            return (200, #"{"items":[{"id":"b","name":"B","type":"show"}],"page":{"has_more":false}}"#)
        }
        let pagedLibraries = try await client.libraries(bearer: auth.accessToken, identity: identity)
        precondition(pagedLibraries.map(\.id) == ["a", "b"])

        FixtureProtocol.handler = { _ in (200, #"{"items":[],"page":{"has_more":true,"next_cursor":"loop"}}"#) }
        do {
            _ = try await client.personalCollections(bearer: auth.accessToken, identity: identity)
            preconditionFailure("Duplicate personal-collection cursor was accepted")
        } catch SiloNativeCollectionsError.incompletePage {}

        FixtureProtocol.handler = { request in
            let cursor = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems?
                .first(where: { $0.name == "cursor" })?.value
            precondition(cursor == nil || cursor == "loop")
            return (200, #"{"items":[{"content_id":"native-1","title":"Movie","type":"movie"}],"page":{"has_more":true,"next_cursor":"loop"}}"#)
        }
        do {
            _ = try await client.members(of: curated[0], bearer: auth.accessToken, identity: identity)
            preconditionFailure("Duplicate continuation was accepted")
        } catch SiloNativeCollectionsError.incompletePage {}
        FixtureProtocol.handler = { _ in (200, #"{"library_id":"different","collections":[],"groups":[]}"#) }
        do {
            _ = try await client.collections(libraryID: "movie-lib", bearer: auth.accessToken, identity: identity)
            preconditionFailure("A different library's collections were accepted")
        } catch SiloNativeCollectionsError.invalidResponse {}
        FixtureProtocol.handler = { _ in (200, #"{"items":[],"page":{"has_more":true}}"#) }
        do {
            _ = try await client.members(of: curated[0], bearer: auth.accessToken, identity: identity)
            preconditionFailure("Missing cursor was treated as complete")
        } catch SiloNativeCollectionsError.incompletePage {}
        FixtureProtocol.handler = { _ in (403, "{}") }
        do {
            _ = try await client.members(of: curated[0], bearer: auth.accessToken, identity: identity)
            preconditionFailure("Failure was reported as an empty collection")
        } catch SiloNativeCollectionsError.unauthorized {}
        print("Silo native Collections transport fixtures passed")
    }
}
