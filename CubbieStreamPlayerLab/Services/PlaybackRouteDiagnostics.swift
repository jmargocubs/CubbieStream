import Foundation

/// A separate, bounded local export. No raw log lines or server-supplied strings enter it.
final class PlaybackRouteReport: @unchecked Sendable {
    enum Route: String { case app, silo_native_v2, mediabrowser_silo_compat, mediabrowser_jellyfin, aether }
    enum Stage: String {
        case source_resolution, native_session, native_item_detail, native_version_selection
        case capabilities_response, playback_start_response, playback_info_response
        case playback_plan, stream_load_hls, stream_load_probe, engine_state
        case startup_timing
    }
    enum Result: String { case started, ready, cancelled, no_playable_version }

    static let shared = PlaybackRouteReport(
        persistenceURL: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("HayReelPlaybackRoutes-v1.json")
    )
    private static let limit = 32
    private static let maximumBytes = 16_384
    private let lock = NSLock()
    private let persistenceURL: URL?
    private var events: [String]

    init(persistenceURL: URL? = nil) {
        self.persistenceURL = persistenceURL
        if let persistenceURL,
           let file = try? FileHandle(forReadingFrom: persistenceURL) {
            defer { try? file.close() }
            if let data = try? file.read(upToCount: Self.maximumBytes + 1),
               data.count <= Self.maximumBytes,
               let saved = try? JSONDecoder().decode([String].self, from: data) {
                events = Array(saved.suffix(Self.limit))
                return
            }
        }
        events = []
    }

    func recordHTTP(_ route: Route, _ stage: Stage, status: Int, body: Data) {
        let fields = PlaybackTransportDiagnosticToken.validationFields(status: status, data: body)
        append("route=\(route.rawValue) stage=\(stage.rawValue) status=\(status) validation_fields=\(fields)")
    }

    func recordNoResponse(_ route: Route, _ stage: Stage) {
        append("route=\(route.rawValue) stage=\(stage.rawValue) result=no_http_response")
    }

    func record(_ route: Route, _ stage: Stage, _ result: Result) {
        append("route=\(route.rawValue) stage=\(stage.rawValue) result=\(result.rawValue)")
    }

    func recordPlanRefused(reason: String) {
        appendPlan("result=refused reason=\(SiloNativePlaybackDiagnostics.terminalReason(reason))")
    }

    func recordPlanAccepted(delivery: String) {
        let token = Self.allowlisted(delivery, values: ["original_http", "server_remux_progressive", "server_remux_hls", "server_transcode_hls"])
        appendPlan("result=playable delivery=\(token)")
    }

    /// Takes only the fixed tokens from `missingPlanInputs`.
    func recordPlanMissing(_ tokens: [String]) { appendPlan("result=invalid_plan missing=\(tokens.joined(separator: ","))") }

    /// Takes only a `PlaybackTransportDiagnosticToken.fieldName` result.
    func recordPlanDecodeFailure(field: String) { appendPlan("result=decode_failed missing=\(field)") }

    private func appendPlan(_ detail: String) {
        append("route=\(Route.silo_native_v2.rawValue) stage=\(Stage.playback_plan.rawValue) \(detail)")
    }

    func recordStreamLoad(_ stage: Stage, source: PlaybackSource) {
        let container = Self.allowlisted(source.container, values: ["mkv", "mp4", "m4v", "mov", "webm", "mpegts", "ts", "hls", "m3u8", "avi"])
        let video = Self.allowlisted(source.videoCodec, values: ["h264", "h265", "hevc", "av1", "vp9", "mpeg2video", "vc1"])
        let audio = Self.allowlisted(source.audioCodec, values: ["aac", "ac3", "eac3", "dts", "truehd", "flac", "opus", "mp3"])
        append("route=aether stage=\(stage.rawValue) result=started container=\(container) video=\(video) audio=\(audio)")
    }

    private static func allowlisted(_ value: String, values: Set<String>) -> String {
        let token = value.lowercased()
        return values.contains(token) ? token : "other"
    }

    /// One sanitized aggregate per tap attempt. Timings are monotonic elapsed milliseconds;
    /// this deliberately carries no media, account, session, or URL identifiers.
    func recordStartupTiming(sourceReadyMilliseconds: Int?, firstPlayingMilliseconds: Int) {
        let sourceReady = sourceReadyMilliseconds.map(String.init) ?? "unobserved"
        append("route=app stage=startup_timing result=ready source_ready_ms=\(sourceReady) first_playing_ms=\(firstPlayingMilliseconds)")
    }

    func recordFailure(_ route: Route, _ stage: Stage, error: Error) {
        let detail: String
        switch error {
        case is CancellationError, URLError.cancelled:
            record(route, stage, .cancelled)
            return
        case SiloNativeCollectionsError.httpStatus(let status), JellyfinAPIError.requestFailed(let status),
             IPTVError.requestFailed(let status):
            detail = "status=\(status)"
        case SiloNativeCollectionsError.unauthorized, MediaServerError.unauthorized, JellyfinAPIError.unauthorized:
            detail = "problem=unauthorized"
        case SiloNativeCollectionsError.invalidEndpoint, JellyfinAPIError.invalidServerURL:
            detail = "problem=invalid_endpoint"
        case SiloNativeCollectionsError.profileRequired:
            detail = "problem=profile_required"
        case SiloNativeCollectionsError.playbackRefused:
            detail = "problem=playback_refused"
        case JellyfinAPIError.forbidden:
            detail = "status=403"
        case is DecodingError, SiloNativeCollectionsError.invalidResponse, JellyfinAPIError.decodingFailed:
            detail = "problem=invalid_response"
        case MediaServerError.unsupportedOperation:
            detail = "problem=unsupported_operation"
        case let network as URLError:
            detail = "problem=network code=\(network.code.rawValue)"
        default:
            detail = "problem=unclassified"
        }
        append("route=\(route.rawValue) stage=\(stage.rawValue) result=failed \(detail)")
    }

    func recordEngineStateFailure(code: Int?, ffmpegCode: Int?) {
        let codeField = code.map { " code=\($0)" } ?? ""
        let ffmpegField = ffmpegCode.map { " ffmpeg_code=\($0)" } ?? ""
        append("route=aether stage=engine_state result=failed\(codeField)\(ffmpegField)")
    }

    @MainActor
    func resolveSource<T>(kind: MediaKind, _ resolve: @MainActor () async throws -> T) async rethrows -> T {
        let label = switch kind {
        case .movie: "movie"
        case .series: "series"
        case .episode: "episode"
        case .live: "live"
        }
        append("route=app stage=source_resolution result=started kind=\(label)")
        do {
            let value = try await resolve()
            record(.app, .source_resolution, .ready)
            return value
        } catch {
            recordFailure(.app, .source_resolution, error: error)
            throw error
        }
    }

    private func append(_ event: String) {
        lock.withLock {
            events.append(event)
            if events.count > Self.limit { events.removeFirst(events.count - Self.limit) }
            persist()
        }
    }

    func snapshot() -> [String] { lock.withLock { events } }

    func clear() { lock.withLock { events.removeAll(); persist() } }

    /// Write synchronously before returning so a native trap during engine load
    /// cannot discard the startup breadcrumb. Atomic replacement preserves the
    /// preceding report if iOS interrupts a write.
    private func persist() {
        guard let persistenceURL, let bytes = try? JSONEncoder().encode(events),
              bytes.count <= Self.maximumBytes else { return }
        try? bytes.write(to: persistenceURL, options: .atomic)
    }
}

/// Keeps playback diagnostics to a small allowlist. Never pass URLs, IDs, headers, or response
/// text through this formatter.
enum PlaybackTransportDiagnosticToken {
    private static let fields: Set<String> = [
        "allowed", "protocolVersions", "protocol_versions", "features", "installationId",
        "installation_id", "outcome", "playbackPlan", "playback_plan", "sessionId", "session_id",
        "stream", "url", "container", "headers", "delivery", "file_id", "profile_id",
        "protocol_version", "start_position", "client_playback_context", "MediaSources",
        "ErrorCode", "PlaySessionId", "UserId", "DeviceProfile", "Id",
        "SupportsDirectPlay", "SupportsDirectStream", "SupportsTranscoding",
        "protocol", "terminal", "reason", "timeline"
    ]

    static func errorCode(_ value: String?) -> String {
        guard let value else { return "none" }
        switch value {
        case "None", "NoCompatibleStream", "NotAllowed", "RateLimitExceeded": return value
        default: return "redacted"
        }
    }

    static func fieldName(_ value: String) -> String {
        fields.contains(value) ? value : "response_body"
    }

    static func field(_ details: String) -> String {
        let marker = "missing field '"
        guard let start = details.range(of: marker)?.upperBound,
              let end = details[start...].firstIndex(of: "'") else { return "response_body" }
        return fieldName(String(details[start..<end]))
    }

    /// Accept only exact schema keys from a bounded validation envelope, never its values.
    static func validationFields(status: Int, data: Data) -> String {
        guard status == 422, data.count <= 16_384,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return "none" }
        let errors = object["errors"] as? [String: Any]
        let fieldNames = errors?.keys.filter { fields.contains($0) }.sorted() ?? []
        return fieldNames.isEmpty ? "none" : fieldNames.joined(separator: ",")
    }

    static func version(_ value: String?) -> String {
        guard let value, !value.isEmpty, value.count <= 24,
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }) else { return "unknown" }
        return value
    }
}

enum SiloNativePlaybackDiagnostics {
    /// Silo playback protocol v3 §7.3 terminal reasons.
    private static let terminalReasons: Set<String> = [
        "adaptation_exhausted", "adaptation_unavailable", "client_hls_unsupported", "conversion_tool_unavailable",
        "hdr_transcode_unsupported", "no_alternate_version", "source_metadata_incomplete", "source_unavailable",
        "source_unreadable", "audio_conversion_unsupported", "video_conversion_unsupported",
        "dv_conversion_unsupported", "transcoding_disabled", "audio_transcoding_disabled",
        "subtitle_conversion_unsupported", "bitrate_policy_unavailable", "subtitle_burn_in_source_unsupported",
        "subtitle_codec_unsupported", "subtitle_track_invalid", "subtitle_track_unavailable",
        "subtitle_unavailable_in_version", "internal_error", "session_expired", "subtitle_artifact_unavailable",
        "capacity_unavailable", "local_transcode_disabled", "stream_limit_reached", "transcode_limit_reached",
        "transcode_start_failed", "transcode_node_unavailable", "transcode_node_capability_unavailable",
        "track_unavailable", "invalid_seek_position", "invalid_replan", "replacement_required",
        "seek_reanchor_route_changed", "seek_reanchor_recipe_unavailable", "seek_reanchor_intent_mismatch",
        "seek_failure_recovery_intent_mismatch", "policy_denied", "routing_policy_unsatisfied",
        "route_capacity_unavailable", "route_capability_unavailable", "route_preparation_failed"
    ]

    static func terminalReason(_ value: String) -> String { terminalReasons.contains(value) ? value : "other" }

    static func missingCapabilityInputs(allowed: Bool, protocolV3: Bool, feature: Bool) -> [String] {
        var missing: [String] = []
        if !allowed { missing.append("allowed") }
        if !protocolV3 { missing.append("protocol_version_3") }
        if !feature { missing.append("playback_plan_v3") }
        return missing
    }

    static func missingPlanInputs(outcome: String?, hasPlan: Bool, hasSession: Bool,
                                  validStreamURL: Bool) -> [String] {
        var missing: [String] = []
        if outcome != "playable" { missing.append("outcome_playable") }
        if !hasPlan { missing.append("playback_plan") }
        if !hasSession { missing.append("session_id") }
        if !validStreamURL { missing.append("stream_url") }
        return missing
    }
}
