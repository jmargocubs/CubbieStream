import Foundation
import OSLog

// Independently implemented against the native v2 wire contract observed in Kyro Build 111.
// Native content IDs are deliberately never presented as MediaBrowser playback IDs.
enum SiloNativeCollectionsError: LocalizedError, Equatable {
    case invalidEndpoint, unauthorized, httpStatus(Int), invalidResponse, incompletePage
    case profileRequired, incorrectPIN
    case incompatibleServer
    /// `reason` is always an allowlisted protocol token or "other", never server text.
    case playbackRefused(reason: String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint: "Enter a valid Silo server URL."
        case .unauthorized: "Authentication was rejected or the session expired."
        case .httpStatus(let code): "Silo returned HTTP \(code)."
        case .invalidResponse: "Silo returned an unexpected response."
        case .incompletePage: "The catalog response was incomplete."
        case .profileRequired: "Select a profile and enter its PIN if required."
        case .incorrectPIN: "The profile PIN was incorrect."
        case .incompatibleServer: "This address did not advertise a compatible Silo native API v2."
        case .playbackRefused(let reason):
            switch reason {
            case "transcoding_disabled", "audio_transcoding_disabled", "local_transcode_disabled":
                "Conversion is turned off on your Silo server, and this version needs it."
            case "source_unavailable", "source_unreadable":
                "Silo can't read this file."
            case "source_metadata_incomplete":
                "Silo hasn't finished analyzing this file. Try again later."
            case "stream_limit_reached", "transcode_limit_reached":
                "Your Silo account is at its stream limit. Stop another stream and try again."
            case "capacity_unavailable", "route_capacity_unavailable", "transcode_node_unavailable":
                "Your Silo server is busy. Try again shortly."
            case "policy_denied", "bitrate_policy_unavailable", "routing_policy_unsatisfied":
                "Your Silo server's settings don't allow playing this version."
            default:
                "Silo can't play this version on this device."
            }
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
    var backdrop: URL? = nil
    var still: URL? = nil
    var year: Int? = nil
    var dateAdded: String? = nil
    var seriesID: String? = nil
    var seriesName: String? = nil
    var season: Int? = nil
    var episode: Int? = nil
    var seconds: Double? = nil
    var played: Bool? = nil
    var runtimeMinutes: Int? = nil
    var favorite: Bool? = nil
    var tmdbID: Int? = nil
    var imdbID: String? = nil
    var tvdbID: Int? = nil

    var videoType: String {
        switch type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "show", "shows", "tv", "tvshow", "tvshows", "television", "series": "series"
        case "movie", "movies", "film": "movie"
        case "episodes": "episode"
        default: type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }
}

/// This transport does not own credentials or select a household profile. The caller must supply
/// an explicit native bearer AND an explicit profile identity from the same account for every read.
/// No native identifiers are ever cast to compatibility identifiers here.
struct SiloNativeCollectionsClient: Sendable {
    private static let playbackLogger = Logger(subsystem: "com.cubbiestream.app", category: "PlaybackTransport")
    struct HomeSection: Sendable {
        let id: String
        let title: String
        let kind: String
        let items: [SiloNativeMember]
    }

    func home(bearer: String, identity: SiloNativeIdentity) async throws -> [HomeSection] {
        let data = try await request("/api/v2/home/sections",
            query: Self.cardArtwork.merging(["backdrop_width": "720", "still_width": "720"]) { _, new in new },
            bearer: bearer, identity: identity)
        return try decode(HomeDocument.self, data).sections.map {
            HomeSection(id: $0.id, title: $0.title, kind: $0.sectionType ?? $0.id,
                        items: $0.items.map(member))
        }
    }

    private static let cardArtwork = ["poster_width": "480"]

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
        var played: Bool? = nil
        var positionSeconds: Double? = nil
        var inProgress: Bool? = nil
        var hasFiles: Bool? = nil
    }
    struct NativeVersion: Sendable {
        let fileID: String
        let resolution: String
        let container: String
        let videoCodec: String
        let audioCodec: String
    }
    struct NativeDetail: Sendable {
        let versions: [NativeVersion]
        let lastFileID: String?
        let resumeSeconds: Double?
        let poster: URL?
        let backdrop: URL?
        let thumb: URL?
    }

    struct DetailCache: Sendable {
        fileprivate struct Key: Hashable, Sendable {
            let scope: UnifiedProviderID
            let item: String
        }
        fileprivate let items = ScopedReadCache<Key, ItemDetailRow>(limit: 256)
    }

    /// Shares only outstanding GETs. Completed reads never substitute for a fresh
    /// permissions or resume/version check, and no playback plan is cached here.
    struct PlaybackReads: Sendable {
        fileprivate struct Key: Hashable, Sendable {
            let providerID: UnifiedProviderID
            let item: String?
            let credentialScope: String
        }
        fileprivate let details = ScopedReadCache<Key, NativeDetail>(limit: 64)
        fileprivate let capabilities = ScopedReadCache<Key, String>(limit: 16)

        fileprivate func key(itemID: String?, bearer: String, identity: SiloNativeIdentity,
                             providerID: UnifiedProviderID) -> Key {
            let fields = [identity.accountID, identity.profileID, identity.profileToken ?? "", bearer]
            let framed = fields.map { "\($0.utf8.count):\($0)" }.joined()
            return Key(providerID: providerID, item: itemID, credentialScope: ArtworkRequestKey.digest(framed))
        }
    }

    func playbackDetail(itemID: String, bearer: String, identity: SiloNativeIdentity,
                        providerID: UnifiedProviderID, reads: PlaybackReads) async throws -> NativeDetail {
        let key = reads.key(itemID: itemID, bearer: bearer, identity: identity, providerID: providerID)
        return try await reads.details.read(key, ttl: .zero, cacheable: { _ in false }) {
            try await self.detail(itemID: itemID, bearer: bearer, identity: identity)
        }
    }

    func playbackInstallationID(bearer: String, identity: SiloNativeIdentity,
                                providerID: UnifiedProviderID, reads: PlaybackReads) async throws -> String {
        let key = reads.key(itemID: nil, bearer: bearer, identity: identity, providerID: providerID)
        return try await reads.capabilities.read(key, ttl: .zero, cacheable: { _ in false }) {
            try await self.playbackInstallationID(bearer: bearer, identity: identity)
        }
    }

    func detail(itemID: String, bearer: String, identity: SiloNativeIdentity,
                includeVersions: Bool = true, cache: DetailCache? = nil,
                scope: UnifiedProviderID? = nil) async throws -> NativeDetail {
        let fetch: @Sendable () async throws -> ItemDetailRow = {
            let data = try await request("/api/v2/catalog/items/\(try segment(itemID))", bearer: bearer, identity: identity)
            return try decode(ItemDetailRow.self, data)
        }
        // Playback continues to read fresh resume/version state. Artwork detail
        // is safe to reuse briefly and only within the current account/profile.
        let item: ItemDetailRow
        if !includeVersions, let cache, let scope {
            item = try await cache.items.read(.init(scope: scope, item: itemID), ttl: .seconds(30), cacheable: { row in
                !([row.posterUrl, row.backdropUrl, row.thumbUrl, row.seriesBackdropUrl, row.bannerUrl]
                    + (row.backdropUrls ?? [])).compactMap { $0 }.contains { value in
                    let exp = URLComponents(string: value)?.queryItems?.first { $0.name == "exp" }?.value.flatMap(Double.init)
                    return exp.map { $0 > 1_000_000_000 && $0 <= Date().timeIntervalSince1970 + 10 } ?? false
                }
            }, fetch: fetch)
        } else { item = try await fetch() }
        let versions: [VersionRow]
        if !includeVersions { versions = [] }
        else if let embedded = item.versions { versions = embedded }
        else {
            let data = try await request("/api/v2/catalog/items/\(try segment(itemID))/versions",
                                         bearer: bearer, identity: identity)
            versions = try decode(VersionList.self, data).items
        }
        return NativeDetail(versions: versions.map {
            NativeVersion(fileID: $0.fileId, resolution: $0.resolution ?? "—",
                          container: $0.container ?? "—", videoCodec: $0.codecVideo ?? "—",
                          audioCodec: $0.codecAudio ?? "—")
        }, lastFileID: item.userData?.lastFileId, resumeSeconds: item.userData?.positionSeconds,
            poster: artworkURL(item.posterUrl), backdrop: ([item.backdropUrl, item.seriesBackdropUrl] + (item.backdropUrls ?? []) + [item.bannerUrl])
                .lazy.compactMap(artworkURL).first, thumb: artworkURL(item.thumbUrl))
    }

    struct PlaybackPlan: Sendable {
        let sessionID: String
        let installationID: String
        let url: URL
        let headers: [String: String]
        let container: String
        let delivery: String
        /// Source second of the HLS playlist's first segment (a resumed remux); nil for a whole timeline.
        let timelineOrigin: Double?
    }

    func playbackInstallationID(bearer: String, identity: SiloNativeIdentity) async throws -> String {
        let appVersion = PlaybackTransportDiagnosticToken.version(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let capabilities: PlaybackCapabilities
        do {
            capabilities = try decodePlayback(PlaybackCapabilities.self,
                from: await request("/api/v2/playback/capabilities", bearer: bearer, identity: identity),
                stage: "capabilities")
        } catch {
            Self.playbackLogger.error("route=silo_native_v2 stage=capabilities app_version=\(appVersion, privacy: .public) result=failed error=\(Self.playbackErrorToken(error), privacy: .public)")
            throw error
        }
        let missingCapabilities = SiloNativePlaybackDiagnostics.missingCapabilityInputs(
            allowed: capabilities.allowed, protocolV3: capabilities.protocolVersions.contains(3),
            feature: capabilities.features.contains("playback_plan_v3"))
        guard missingCapabilities.isEmpty else {
            Self.playbackLogger.error("route=silo_native_v2 stage=capabilities app_version=\(appVersion, privacy: .public) result=unsupported missing=\(missingCapabilities.joined(separator: ","), privacy: .public)")
            throw SiloNativeCollectionsError.invalidResponse
        }
        Self.playbackLogger.info("route=silo_native_v2 stage=capabilities app_version=\(appVersion, privacy: .public) result=accepted protocol_v3=true feature=playback_plan_v3")
        return capabilities.installationId
    }

    func startPlayback(fileID: String, profileID: String, bearer: String,
                       identity: SiloNativeIdentity, startSeconds: Double?,
                       installationID: String? = nil) async throws -> PlaybackPlan {
        let appVersion = PlaybackTransportDiagnosticToken.version(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let resolvedInstallationID: String
        if let installationID {
            resolvedInstallationID = installationID
        } else {
            resolvedInstallationID = try await playbackInstallationID(bearer: bearer, identity: identity)
        }
        let subtitles: [String: Any] = ["embedded_text": true, "sidecar_text": true,
            "ass_styling": true, "embedded_bitmap": true, "sidecar_bitmap": false,
            "font_attachments": true]
        let video = ["h264", "hevc", "mpeg4", "vp9", "av1"]
        let audio = ["aac", "ac3", "eac3", "mp3", "flac", "opus", "dts", "truehd"]
        let containers = ["mp4", "mkv", "mov", "m4v", "webm", "ts", "hls"]
        let delivery: [String: Any] = ["enabled": true, "supported_on_device": true,
            "containers": containers, "video_codecs": video, "audio_decode_codecs": audio,
            "audio_passthrough_codecs": [], "subtitles": subtitles, "features": [],
            "auth_header_refresh": false, "validated_claims": [], "transformations": []]
        // AetherEngine presents HDR10/HDR10+/HLG/DV itself from the original bytes (protocol §3).
        let original = delivery.merging(["validated_claims": ["client_managed_dynamic_range_v1"]]) { _, new in new }
        // Progressive remux has no byte ranges (§4) and our probe load needs seeking, so ask for HLS.
        let progressive = delivery.merging(["enabled": false]) { _, new in new }
        let context: [String: Any] = ["protocol_version": 3, "form_factor": "phone",
            "app_version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0",
            "device": ["platform": "ios", "manufacturer": "Apple"], "output": [:] as [String: String],
            "deliveries": ["original_http": original, "progressive": progressive, "hls": delivery]]
        var body: [String: Any] = ["installation_id": resolvedInstallationID,
            "protocol_version": 3, "client_features": ["playback_plan_v3", "neutral_playback_v3_contract_v1"],
            "file_id": fileID, "profile_id": profileID,
            "playback_attempt_id": UUID().uuidString.lowercased(), "quality_preference": "auto",
            "subtitle_fidelity_preference": "compatible", "metered": false,
            "client_capabilities": ["video_evidence": "declared", "audio_evidence": "declared",
                "codecs_video": video, "codecs_video_hardware": video, "codecs_audio": audio,
                "containers": containers, "hdr": false],
            "client_playback_context": context]
        if let startSeconds, startSeconds > 0 { body["start_position"] = startSeconds }
        let payload = try JSONSerialization.data(withJSONObject: body)
        let response: PlaybackDecision
        do {
            response = try decodePlayback(PlaybackDecision.self,
                from: await request("/api/v2/playback/start", method: "POST", body: payload,
                              bearer: bearer, identity: identity), stage: "playback_start")
        } catch {
            Self.playbackLogger.error("route=silo_native_v2 stage=playback_start app_version=\(appVersion, privacy: .public) result=failed error=\(Self.playbackErrorToken(error), privacy: .public)")
            throw error
        }
        if response.outcome == "adaptation_unavailable", let terminal = response.terminal {
            let reason = SiloNativePlaybackDiagnostics.terminalReason(terminal.reason)
            PlaybackRouteReport.shared.recordPlanRefused(reason: reason)
            Self.playbackLogger.error("route=silo_native_v2 stage=playback_start app_version=\(appVersion, privacy: .public) result=refused reason=\(reason, privacy: .public)")
            throw SiloNativeCollectionsError.playbackRefused(reason: reason)
        }
        let proposedURL = response.playbackPlan.flatMap { streamURL($0.stream.url) }
        let validURL = proposedURL.map { ["https", "http"].contains($0.scheme?.lowercased() ?? "") } ?? false
        let missingPlan = SiloNativePlaybackDiagnostics.missingPlanInputs(
            outcome: response.outcome, hasPlan: response.playbackPlan != nil,
            hasSession: response.sessionId != nil || response.playbackPlan?.sessionId != nil,
            validStreamURL: validURL)
        guard missingPlan.isEmpty, let plan = response.playbackPlan,
              let sessionID = response.sessionId ?? plan.sessionId, let url = proposedURL else {
            PlaybackRouteReport.shared.recordPlanMissing(missingPlan)
            Self.playbackLogger.error("route=silo_native_v2 stage=playback_start app_version=\(appVersion, privacy: .public) result=invalid_plan missing=\(missingPlan.joined(separator: ","), privacy: .public)")
            throw SiloNativeCollectionsError.invalidResponse
        }
        PlaybackRouteReport.shared.recordPlanAccepted(delivery: plan.delivery)
        Self.playbackLogger.info("route=silo_native_v2 stage=playback_start app_version=\(appVersion, privacy: .public) result=playable")
        let isHLS = plan.stream.protocol == "hls"
        return PlaybackPlan(sessionID: sessionID, installationID: resolvedInstallationID,
            url: url, headers: plan.stream.headers, container: isHLS ? "hls" : plan.stream.container ?? "—",
            delivery: plan.delivery, timelineOrigin: isHLS ? plan.timeline?.timelineOffsetSeconds.flatMap { $0 > 0 ? $0 : nil } : nil)
    }

    /// `stream.url` is relative to the API root (`<server>/api/v2`), including any server path prefix.
    private func streamURL(_ raw: String) -> URL? {
        guard raw.hasPrefix("/"), !raw.hasPrefix("//") else { return URL(string: raw, relativeTo: serverURL)?.absoluteURL }
        let prefix = serverURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var path = raw
        if !prefix.isEmpty, path.hasPrefix("/\(prefix)/") { path.removeFirst(prefix.count + 1) }
        if !path.hasPrefix("/api/") { path = "/api/v2" + path }
        return URL(string: (prefix.isEmpty ? "" : "/" + prefix) + path, relativeTo: serverURL)?.absoluteURL
    }

    private static func playbackErrorToken(_ error: Error) -> String {
        switch error {
        case SiloNativeCollectionsError.unauthorized: "unauthorized"
        case SiloNativeCollectionsError.httpStatus(let status): "http_\(status)"
        case SiloNativeCollectionsError.invalidResponse: "invalid_response"
        case SiloNativeCollectionsError.invalidEndpoint: "invalid_endpoint"
        case SiloNativeCollectionsError.incompletePage: "incomplete_response"
        case SiloNativeCollectionsError.playbackRefused: "playback_refused"
        default: "decode_or_transport"
        }
    }

    private func decodePlayback<T: Decodable>(_ type: T.Type, from data: Data, stage: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(type, from: data) }
        catch DecodingError.keyNotFound(let key, _) {
            let field = PlaybackTransportDiagnosticToken.fieldName(key.stringValue)
            Self.playbackLogger.error("route=silo_native_v2 stage=\(stage, privacy: .public) result=decode_failed missing=\(field, privacy: .public)")
            PlaybackRouteReport.shared.recordPlanDecodeFailure(field: field)
            throw SiloNativeCollectionsError.invalidResponse
        }
        catch {
            let path: [CodingKey] = switch error as? DecodingError {
            case .typeMismatch(_, let context), .valueNotFound(_, let context): context.codingPath
            default: []
            }
            PlaybackRouteReport.shared.recordPlanDecodeFailure(
                field: PlaybackTransportDiagnosticToken.fieldName(path.last?.stringValue ?? ""))
            throw SiloNativeCollectionsError.invalidResponse
        }
    }

    func progress(sessionID: String, installationID: String, sequence: Int,
                  seconds: Double, paused: Bool, bearer: String, identity: SiloNativeIdentity) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["installation_id": installationID,
            "sequence": sequence, "position": max(0, seconds), "is_paused": paused])
        _ = try await request("/api/v2/playback/\(try segment(sessionID))/progress", method: "POST",
                              body: body, bearer: bearer, identity: identity)
    }

    func stop(sessionID: String, installationID: String, sequence: Int,
              seconds: Double?, bearer: String, identity: SiloNativeIdentity) async throws {
        var payload: [String: Any] = ["installation_id": installationID, "stop_id": UUID().uuidString.lowercased()]
        if let seconds { payload["sequence"] = sequence; payload["position"] = max(0, seconds); payload["is_paused"] = true }
        let body = try JSONSerialization.data(withJSONObject: payload)
        _ = try await request("/api/v2/playback/\(try segment(sessionID))", method: "DELETE",
                              body: body, bearer: bearer, identity: identity)
    }

    func artworkData(at url: URL, bearer: String, identity: SiloNativeIdentity) async throws -> Data {
        guard ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
            throw SiloNativeCollectionsError.invalidEndpoint
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let sameOrigin = url.scheme == serverURL.scheme && url.host == serverURL.host && url.port == serverURL.port
        if sameOrigin {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            request.setValue(identity.profileID, forHTTPHeaderField: "X-Profile-Id")
            if let proof = identity.profileToken { request.setValue(proof, forHTTPHeaderField: "X-Profile-Token") }
        }
        let (data, response) = try await measured(request,
            redirectOrigin: sameOrigin ? serverURL : nil, operation: "artwork")
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SiloNativeCollectionsError.invalidResponse
        }
        return data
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
            overview: $0.overview, still: artworkURL($0.stillUrl),
            played: $0.userData?.played, positionSeconds: $0.userData?.positionSeconds,
            inProgress: $0.userData?.isInProgress, hasFiles: $0.files.map { !$0.isEmpty }) }
    }

    /// Uses the native history card's exact watched episode ID as an anchor. Native IDs
    /// are opaque; do not infer episode numbers from them or mix in compatibility IDs.
    func nextUp(bearer: String, identity: SiloNativeIdentity) async throws -> (items: [SiloNativeMember], failures: Int) {
        var seen = Set<String>()
        var candidates: [HistoryCard] = []
        var historyCount = 0
        var query = ["limit": "60"]
        var cursors = Set<String>()
        for _ in 0..<3 {
            try Task.checkCancellation()
            let data = try await request("/api/v2/history", query: query, bearer: bearer, identity: identity)
            let history = try decode(HistoryPage.self, data)
            historyCount += history.items.count
            candidates += history.items.filter {
                $0.type == "series" && seen.insert($0.contentId).inserted && $0.watch.completed
            }.prefix(12 - candidates.count)
            if candidates.count == 12 || !history.page.hasMore { break }
            guard let cursor = history.page.nextCursor, !cursor.isEmpty, cursors.insert(cursor).inserted else {
                throw SiloNativeCollectionsError.incompletePage
            }
            query["cursor"] = cursor
        }
        var results: [SiloNativeMember] = []
        var failures = 0
        // Keep expansion bounded, and preserve the server's history ordering.
        for start in stride(from: 0, to: candidates.count, by: 4) {
            try Task.checkCancellation()
            let batch = await withTaskGroup(of: (Int, Result<SiloNativeMember?, Error>).self) { group in
                for index in start..<min(start + 4, candidates.count) {
                    let card = candidates[index]
                    group.addTask {
                        do { return (index, .success(try await successor(to: card, bearer: bearer, identity: identity))) }
                        catch { return (index, .failure(error)) }
                    }
                }
                var batch: [(Int, Result<SiloNativeMember?, Error>)] = []
                for await value in group { batch.append(value) }
                return batch.sorted { $0.0 < $1.0 }
            }
            try Task.checkCancellation()
            for (_, result) in batch {
                switch result {
                case .success(let item): if let item { results.append(item) }
                case .failure: failures += 1
                }
            }
        }
        ArtworkDiagnostics.record(.home, "native-next-up history=\(historyCount) eligible=\(candidates.count) matched=\(results.count) failures=\(failures)")
        return (results, failures)
    }

    private func successor(to card: HistoryCard, bearer: String, identity: SiloNativeIdentity) async throws -> SiloNativeMember? {
        let seasons = try await seasons(seriesID: card.contentId, bearer: bearer, identity: identity)
        var foundAnchor = false
        for season in Set(seasons.map(\.number)).filter({ $0 > 0 }).sorted().prefix(30) {
            try Task.checkCancellation()
            let episodes = try await episodes(seriesID: card.contentId, seasonNumber: season, bearer: bearer, identity: identity)
            for episode in episodes.filter({ $0.seasonNumber == season && $0.episodeNumber > 0 })
                .sorted(by: { ($0.episodeNumber, $0.id) < ($1.episodeNumber, $1.id) }) {
                if episode.id == card.watch.mediaItemId { foundAnchor = true; continue }
                guard foundAnchor, episode.played != true, episode.hasFiles != false else { continue }
                // An in-progress successor belongs in Continue Watching, not Next Up.
                guard episode.inProgress != true, (episode.positionSeconds ?? 0) <= 0 else { return nil }
                return SiloNativeMember(contentID: episode.id, title: episode.title, type: "episode",
                    poster: artworkURL(card.posterUrl), overview: episode.overview, still: episode.still,
                    seriesID: card.contentId, seriesName: card.title, season: season, episode: episode.episodeNumber)
            }
        }
        return nil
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
        var query = Self.cardArtwork.merging(["type": type, "limit": "100"]) { _, new in new }
        if let cursor { query["cursor"] = cursor }
        let data = try await request("/api/v2/catalog", query: query, bearer: bearer, identity: identity)
        let page = try decode(MemberPage.self, data)
        guard !page.page.hasMore || (page.page.nextCursor?.isEmpty == false) else {
            throw SiloNativeCollectionsError.incompletePage
        }
        return CatalogPage(items: page.items.map(member), nextCursor: page.page.hasMore ? page.page.nextCursor : nil)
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
                 identity: SiloNativeIdentity, mediaType: String? = nil,
                 includeOwningLibrary: Bool? = nil, firstPageOnly: Bool = false) async throws -> [SiloNativeMember] {
        guard !collection.id.isEmpty else { throw SiloNativeCollectionsError.invalidResponse }
        var query = Self.cardArtwork
        query.merge(["source": collection.kind == .personal ? "user_collection" : "library_collection",
                     "collection_id": collection.id, "limit": firstPageOnly ? "1" : "60", "match": "all"]) { _, new in new }
        // Scope curated collections to their owning library and requested medium. A bare
        // collection ID is not a sufficient catalog identity across libraries.
        if includeOwningLibrary ?? (mediaType != nil),
           case .curated(let libraryID) = collection.kind, !libraryID.isEmpty {
            query["library_id"] = libraryID
        }
        if let mediaType { query["type"] = mediaType }
        var seen = Set<String>()
        var result: [SiloNativeMember] = []
        for _ in 0..<100 {
            try Task.checkCancellation()
            let data = try await request("/api/v2/catalog", query: query, bearer: bearer, identity: identity)
            let page = try decode(MemberPage.self, data)
            ArtworkDiagnostics.record(.collections, "membership-page scoped=\(query["library_id"] != nil) page=\(seen.count + 1) returned=\(page.items.count) more=\(page.page.hasMore)")
            result += page.items.map(member)
            if firstPageOnly { return result }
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
        request.timeoutInterval = path == "/api/v2/playback/start" ? 45 : 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if let identity {
            request.setValue(identity.profileID, forHTTPHeaderField: "X-Profile-Id")
            if let proof = identity.profileToken { request.setValue(proof, forHTTPHeaderField: "X-Profile-Token") }
        }
        let operation: String
        if path.hasSuffix("/collections") { operation = "collections" }
        else if path == "/api/v2/user/libraries" { operation = "libraries" }
        else if path == "/api/v2/catalog" { operation = query["collection_id"] == nil ? "catalog" : "collection-members" }
        else if path == "/api/v2/home/sections" { operation = "home" }
        else if path == "/api/v2/history" { operation = "history" }
        else if path == "/api/v2/auth/login" { operation = "login" }
        else if path == "/api/v2/auth/refresh" { operation = "refresh-session" }
        else if path == "/api/v2/profiles" { operation = "profiles" }
        else if path.hasSuffix("/verify-pin") { operation = "verify-profile" }
        else if path.hasPrefix("/api/v2/catalog/items/") { operation = "item-detail" }
        else { operation = "" }
        let playbackStage: PlaybackRouteReport.Stage? = switch path {
        case "/api/v2/playback/capabilities": .capabilities_response
        case "/api/v2/playback/start": .playback_start_response
        default: nil
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await measured(request, redirectOrigin: serverURL, operation: operation)
        } catch {
            if let playbackStage, !Task.isCancelled {
                PlaybackRouteReport.shared.recordNoResponse(.silo_native_v2, playbackStage)
            }
            throw error
        }
        guard let http = response as? HTTPURLResponse,
              http.url?.scheme == serverURL.scheme, http.url?.host == serverURL.host,
              http.url?.port == serverURL.port else {
            if let playbackStage { PlaybackRouteReport.shared.recordNoResponse(.silo_native_v2, playbackStage) }
            throw SiloNativeCollectionsError.invalidResponse
        }
        if let playbackStage {
            PlaybackRouteReport.shared.recordHTTP(.silo_native_v2, playbackStage, status: http.statusCode, body: data)
            let fields = PlaybackTransportDiagnosticToken.validationFields(status: http.statusCode, data: data)
            Self.playbackLogger.log(level: http.statusCode < 400 ? .info : .error, "route=silo_native_v2 stage=\(path.hasSuffix("/start") ? "playback_start_response" : "capabilities_response", privacy: .public) status=\(http.statusCode, privacy: .public) validation_fields=\(fields, privacy: .public)")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 { throw SiloNativeCollectionsError.unauthorized }
            throw SiloNativeCollectionsError.httpStatus(http.statusCode)
        }
        return data
    }

    private func measured(_ request: URLRequest, redirectOrigin: URL?, operation: String) async throws -> (Data, URLResponse) {
        guard !operation.isEmpty, ArtworkDiagnostics.isEnabled, let url = request.url else {
            return try await session.data(for: request, delegate: redirectOrigin.map { SameOriginRedirects(origin: $0) })
        }
        let start = ProcessInfo.processInfo.systemUptime
        let id = ArtworkDiagnostics.asset(url)
        let category: ArtworkDiagnostics.Category = operation == "collection-members" || operation == "collections"
            ? .collections : (operation == "home" || operation == "history" ? .home : .providers)
        ArtworkDiagnostics.record("native-start operation=\(operation) request=\(id)")
        do {
            let result = try await session.data(for: request, delegate: SameOriginRedirects(origin: redirectOrigin, diagnosticID: id))
            ArtworkDiagnostics.response(url: url, http: result.1 as? HTTPURLResponse,
                                        bytes: result.0.count, since: start, fetch: "native")
            ArtworkDiagnostics.record(category, "native operation=\(operation) status=\((result.1 as? HTTPURLResponse)?.statusCode ?? 0) ms=\(ArtworkDiagnostics.milliseconds(since: start))")
            return result
        } catch {
            ArtworkDiagnostics.record("native-error operation=\(operation) request=\(id) code=\((error as NSError).code) ms=\(ArtworkDiagnostics.milliseconds(since: start))")
            ArtworkDiagnostics.record(category, "native operation=\(operation) outcome=\(Task.isCancelled || (error as? URLError)?.code == .cancelled ? "cancelled" : "transport-failed") ms=\(ArtworkDiagnostics.milliseconds(since: start))")
            throw error
        }
    }

    private func member(_ row: MemberRow) -> SiloNativeMember {
        SiloNativeMember(contentID: row.contentId, title: row.title, type: row.type,
            poster: artworkURL(row.posterUrl), overview: row.overview,
            backdrop: artworkURL(row.backdropUrl) ?? artworkURL(row.seriesBackdropUrl), still: artworkURL(row.stillUrl ?? row.thumbUrl),
            year: row.year, dateAdded: row.addedAt ?? row.dateAdded ?? row.dateCreated, seriesID: row.seriesId,
            seriesName: row.seriesTitle, season: row.seasonNumber, episode: row.episodeNumber,
            seconds: row.userData?.positionSeconds ?? row.userState?.positionSeconds ?? row.positionSeconds,
            played: row.userData?.played ?? row.userState?.played, runtimeMinutes: row.runtime,
            favorite: row.userData?.isFavorite ?? row.userState?.isFavorite,
            tmdbID: row.tmdbId?.value, imdbID: row.imdbId?.value, tvdbID: row.tvdbId?.value)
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
        guard let raw, !raw.isEmpty, let url = URL(string: raw, relativeTo: serverURL)?.absoluteURL,
              url.user == nil, url.password == nil,
              url.scheme == "https" || (url.scheme == "http" && url.host == serverURL.host && url.port == serverURL.port)
        else { return nil }
        return url
    }

    private struct LoginBody: Encodable { let username: String; let password: String }
    private struct RefreshBody: Encodable {
        let refreshToken: String
        enum CodingKeys: String, CodingKey {
            case refreshToken = "refresh_token"
        }
    }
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
        let userData: UserDataRow?
        let files: [VersionRow]?
    }
    private struct HistoryPage: Decodable { let items: [HistoryCard]; let page: Page }
    private struct HistoryCard: Decodable {
        let contentId: String; let type: String; let title: String; let posterUrl: String?
        let watch: Watch
        struct Watch: Decodable { let mediaItemId: String; let completed: Bool }
    }
    fileprivate struct VersionRow: Decodable, Sendable {
        let fileId: String; let resolution: String?; let container: String?
        let codecVideo: String?; let codecAudio: String?
    }
    private struct VersionList: Decodable { let items: [VersionRow] }
    fileprivate struct ItemDetailRow: Decodable, Sendable {
        let versions: [VersionRow]?
        let userData: UserDataRow?
        let posterUrl: String?; let backdropUrl: String?; let thumbUrl: String?
        let seriesBackdropUrl: String?; let backdropUrls: [String]?; let bannerUrl: String?
    }
    fileprivate struct UserDataRow: Decodable, Sendable {
        let positionSeconds: Double?; let lastFileId: String?; let played: Bool?; let isFavorite: Bool?
        let isInProgress: Bool?
    }
    private struct PlaybackCapabilities: Decodable {
        let installationId: String; let allowed: Bool; let protocolVersions: [Int]; let features: [String]
    }
    private struct PlaybackDecision: Decodable {
        let outcome: String?; let sessionId: String?; let playbackPlan: PlaybackPlanRow?
        let terminal: TerminalRow?
    }
    private struct TerminalRow: Decodable { let reason: String }
    private struct TimelineRow: Decodable { let timelineOffsetSeconds: Double? }
    private struct PlaybackPlanRow: Decodable {
        let sessionId: String?; let delivery: String; let stream: PlaybackStreamRow; let timeline: TimelineRow?
    }
    private struct PlaybackStreamRow: Decodable {
        let url: String; let `protocol`: String?; let container: String?; let headers: [String: String]
    }
    private struct MemberRow: Decodable {
        let contentId: String; let title: String; let type: String; let posterUrl: String?; let overview: String?
        let backdropUrl: String?; let seriesBackdropUrl: String?; let stillUrl: String?; let thumbUrl: String?
        let year: Int?; let addedAt: String?; let dateAdded: String?; let dateCreated: String?
        let seriesId: String?; let seriesTitle: String?
        let seasonNumber: Int?; let episodeNumber: Int?; let runtime: Int?
        let positionSeconds: Double?; let userData: UserDataRow?; let userState: UserDataRow?
        let tmdbId: ExternalNumber?; let imdbId: ExternalIMDb?; let tvdbId: ExternalNumber?
    }
    private struct ExternalIMDb: Decodable {
        let value: String?
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            value = (try? container.decode(String.self))?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
    }
    private struct ExternalNumber: Decodable {
        let value: Int?
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let number = (try? container.decode(Int.self)) ??
                (try? container.decode(String.self)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            value = number.flatMap { $0 > 0 ? $0 : nil }
        }
    }
    private struct HomeDocument: Decodable {
        let sections: [Section]
        struct Section: Decodable {
            let id: String; let title: String; let sectionType: String?; let items: [MemberRow]
        }
    }

    private final class SameOriginRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let origin: URL?
        let diagnosticID: String?
        init(origin: URL?, diagnosticID: String? = nil) {
            self.origin = origin
            self.diagnosticID = diagnosticID
        }

#if DEBUG || ARTWORK_DIAGNOSTICS
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            guard let diagnosticID, let last = metrics.transactionMetrics.last else { return }
            let ttfb = last.responseStartDate.flatMap { end in last.requestStartDate.map { Int(end.timeIntervalSince($0) * 1000) } }
            ArtworkDiagnostics.record("native-metrics request=\(diagnosticID) ttfbMs=\(ttfb ?? -1) fetch=\(last.resourceFetchType.rawValue) redirects=\(metrics.redirectCount)")
        }
#endif

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            guard let origin else { completionHandler(request); return }
            guard let url = request.url, url.scheme == origin.scheme, url.host == origin.host,
                  url.port == origin.port else { completionHandler(nil); return }
            completionHandler(request)
        }
    }
}
